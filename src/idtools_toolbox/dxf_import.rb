# encoding: UTF-8
# 室內設計工具箱 — DXF 平面圖自動建模（單位：cm）
#
# 讀取 AutoCAD 匯出的 DXF（ASCII），依圖層自動建立：
#   牆（WALL）、柱（COLUMN）、樑（BEAM 線 + BEAM_TEXT 的「寬x深」標註）、
#   門洞門楣（牆與牆之間的缺口 + 附近有 DOOR 圖層物件）、
#   窗（缺口內有 WINDOW 圖層矩形 → 窗台 + 窗楣 + 玻璃；窗框與牆同厚 → 落地窗）
# 圖層名稱可以在對話框裡改。
#
# 解析與規劃（parse / plan）不依賴 SketchUp，可以單獨測試；build 才會建立幾何。

module IDTools
  module DXFImport
    extend self

    EPS = 1e-6
    MAX_T = 50.0 # 缺口的牆厚上限（cm），超過視為空間而非門窗洞

    # ---------- 讀 DXF ----------
    def read_text(path)
      raw = File.binread(path)
      s = raw.dup.force_encoding('UTF-8')
      return s if s.valid_encoding?
      begin
        raw.dup.force_encoding('CP950').encode('UTF-8', invalid: :replace, undef: :replace)
      rescue StandardError
        raw.dup.force_encoding('BINARY').encode('UTF-8', invalid: :replace, undef: :replace)
      end
    end

    # 回傳 [{type:, layer:, codes: [[code, value], ...]}]（只讀 ENTITIES 區段）
    def parse(text)
      lines = text.split(/\r?\n/).map(&:strip)
      start = nil
      lines.each_with_index do |v, i|
        if v == 'ENTITIES' && i > 0 && lines[i - 1] == '2'
          start = i + 1
          break
        end
      end
      raise ArgumentError, '找不到 ENTITIES 區段，請確認是 ASCII 格式的 DXF' unless start
      ents = []
      cur = nil
      i = start
      while i < lines.size - 1
        code = lines[i]
        val = lines[i + 1]
        if code == '0'
          ents << cur if cur
          break if val == 'ENDSEC'
          cur = { type: val, codes: [] }
        elsif cur
          cur[:codes] << [code.to_i, val]
        end
        i += 2
      end
      ents.each { |e| e[:layer] = (e[:codes].find { |c, _| c == 8 } || [nil, ''])[1] }
      ents
    end

    def f(e, code, default = nil)
      c = e[:codes].find { |k, _| k == code }
      c ? c[1].to_f : default
    end

    def s(e, code)
      c = e[:codes].find { |k, _| k == code }
      c && c[1]
    end

    def poly_points(e)
      xs = e[:codes].select { |k, _| k == 10 }.map { |_, v| v.to_f }
      ys = e[:codes].select { |k, _| k == 20 }.map { |_, v| v.to_f }
      xs.zip(ys)
    end

    def layer_in?(e, names)
      names.any? { |n| e[:layer].casecmp?(n) }
    end

    def bbox(pts)
      xs = pts.map(&:first)
      ys = pts.map(&:last)
      [xs.min, ys.min, xs.max, ys.max]
    end

    def rect_pts(r)
      x0, y0, x1, y1 = r
      [[x0, y0], [x1, y0], [x1, y1], [x0, y1]]
    end

    def overlap?(a, b, tol = 0.0)
      a[0] < b[2] + tol && b[0] < a[2] + tol && a[1] < b[3] + tol && b[1] < a[3] + tol
    end

    def inside?(pt, r, tol)
      pt[0] >= r[0] - tol && pt[0] <= r[2] + tol && pt[1] >= r[1] - tol && pt[1] <= r[3] + tol
    end

    def seg_dist(p, a, b)
      ax, ay = a
      bx, by = b
      px, py = p
      dx = bx - ax
      dy = by - ay
      len2 = dx * dx + dy * dy
      t = len2 < EPS ? 0.0 : [[((px - ax) * dx + (py - ay) * dy) / len2, 0.0].max, 1.0].min
      Math.hypot(px - (ax + t * dx), py - (ay + t * dy))
    end

    # ---------- 規劃：把 DXF 轉成要建立的方塊清單 ----------
    # opts: fh, door_h, sill, head, beam_deduct, layers: {wall:, col:, beam:, beam_text:, window:, door:}
    # 回傳 {solids: [{kind:, name:, pts:, z0:, z1:}], lines: [[p, q], ...], report: {...}}
    def plan(ents, opts)
      ly = opts[:layers]
      fh = opts[:fh]
      solids = []
      add = ->(kind, name, pts, z0, z1) { solids << { kind: kind, name: name, pts: pts, z0: z0, z1: z1 } if z1 - z0 > 0.01 }

      polys = ->(names) do
        ents.select { |e| e[:type] == 'LWPOLYLINE' && layer_in?(e, names) }
            .map { |e| poly_points(e) }.select { |p| p.size >= 3 }
      end

      walls = polys.(ly[:wall])
      cols = polys.(ly[:col])
      wins = polys.(ly[:window]).map { |p| bbox(p) }

      walls.each { |p| add.(:wall, '牆', p, 0, fh) }
      cols.each { |p| add.(:col, '柱', p, 0, fh) }

      # 門的位置記號：DOOR 圖層的 INSERT 插入點、ARC 圓心、LINE 端點
      door_pts = []
      ents.select { |e| layer_in?(e, ly[:door]) }.each do |e|
        case e[:type]
        when 'INSERT', 'ARC', 'CIRCLE' then door_pts << [f(e, 10, 0), f(e, 20, 0)]
        when 'LINE' then door_pts << [f(e, 10, 0), f(e, 20, 0)] << [f(e, 11, 0), f(e, 21, 0)]
        end
      end

      # ---- 缺口偵測（牆、柱的外框之間）----
      obs = (walls + cols).map { |p| bbox(p) }
      gaps = []
      obs.each_with_index do |a, i|
        obs.each_with_index do |b, j|
          next if i == j
          # 水平缺口：a 在左、b 在右，Y 範圍重疊
          y0 = [a[1], b[1]].max
          y1 = [a[3], b[3]].min
          if y1 - y0 >= 6 && y1 - y0 <= MAX_T && b[0] - a[2] >= 20 && b[0] - a[2] <= 260
            gaps << [a[2], y0, b[0], y1]
          end
          # 垂直缺口：a 在下、b 在上，X 範圍重疊
          x0 = [a[0], b[0]].max
          x1 = [a[2], b[2]].min
          if x1 - x0 >= 6 && x1 - x0 <= MAX_T && b[1] - a[3] >= 20 && b[1] - a[3] <= 260
            gaps << [x0, a[3], x1, b[1]]
          end
        end
      end
      gaps.uniq! { |g| g.map { |v| v.round(1) } }
      # 缺口中間不能夾著其他牆或柱
      gaps.reject! { |g| obs.any? { |o| overlap?(g, o, -0.5) } }

      n_door = 0
      n_win = 0
      gaps.each do |g|
        thick = [g[2] - g[0], g[3] - g[1]].min
        hit = wins.select { |w| overlap?(g, w, -0.5) }
        if hit.any?
          hit.each do |w|
            gx = [[g[0], w[0]].max, g[1], [g[2], w[2]].min, g[3]]
            gx = [g[0], [g[1], w[1]].max, g[2], [g[3], w[3]].min] if (g[2] - g[0]) < (g[3] - g[1])
            wt = [w[2] - w[0], w[3] - w[1]].min
            full = wt >= thick * 0.8 # 窗框與牆同厚 → 落地窗
            sill = full ? 0.0 : opts[:sill]
            head = full ? fh : opts[:head]
            add.(:wall, '窗台', rect_pts(gx), 0, sill)
            add.(:wall, '窗楣', rect_pts(gx), head, fh)
            # 玻璃：沿窗框中心線，厚 2
            if (gx[2] - gx[0]) >= (gx[3] - gx[1])
              cy = (w[1] + w[3]) / 2.0
              add.(:glass, full ? '落地窗玻璃' : '窗玻璃', rect_pts([gx[0], cy - 1, gx[2], cy + 1]), sill, head)
            else
              cx = (w[0] + w[2]) / 2.0
              add.(:glass, full ? '落地窗玻璃' : '窗玻璃', rect_pts([cx - 1, gx[1], cx + 1, gx[3]]), sill, head)
            end
            n_win += 1
          end
        elsif door_pts.any? { |p| inside?(p, g, 5) }
          add.(:wall, '門楣', rect_pts(g), opts[:door_h], fh)
          n_door += 1
        end
      end

      # ---- 樑：BEAM_TEXT「寬x深」→ 找最近的 BEAM 線，往文字那一側長出樑寬 ----
      blines = ents.select { |e| e[:type] == 'LINE' && layer_in?(e, ly[:beam]) }
                   .map { |e| [[f(e, 10), f(e, 20)], [f(e, 11), f(e, 21)]] }
      texts = ents.select { |e| %w[TEXT MTEXT].include?(e[:type]) && layer_in?(e, ly[:beam_text] + ly[:beam]) }
      beams = []
      texts.each do |e|
        m = s(e, 1).to_s.match(/(\d+(?:\.\d+)?)\s*[xX×*＊]\s*(\d+(?:\.\d+)?)/)
        next unless m
        bw = m[1].to_f
        bd = m[2].to_f
        tp = [f(e, 10, 0), f(e, 20, 0)]
        ln = blines.min_by { |a, b| seg_dist(tp, a, b) }
        next unless ln
        (ax, ay), (bx, by) = ln
        if (ay - by).abs < 0.5 # 水平線
          side = tp[1] >= ay ? 1 : -1
          r = [[ax, bx].min, [ay, ay + side * bw].min, [ax, bx].max, [ay, ay + side * bw].max]
        elsif (ax - bx).abs < 0.5 # 垂直線
          side = tp[0] >= ax ? 1 : -1
          r = [[ax, ax + side * bw].min, [ay, by].min, [ax, ax + side * bw].max, [ay, by].max]
        else
          next
        end
        next if beams.any? { |b, _| b.zip(r).all? { |u, v| (u - v).abs < 1 } }
        beams << [r, bd, m[0]]
      end
      beams.each do |r, bd, label|
        add.(:beam, "樑 #{label}", rect_pts(r), fh - (bd - opts[:beam_deduct]), fh)
      end

      # ---- 2D 參考線 ----
      lines = []
      ents.each do |e|
        next if e[:layer].to_s.include?('圖框')
        case e[:type]
        when 'LINE'
          lines << [[f(e, 10), f(e, 20)], [f(e, 11), f(e, 21)]]
        when 'LWPOLYLINE'
          pts = poly_points(e)
          closed = (f(e, 70, 0).to_i & 1) == 1
          pts.each_cons(2) { |a, b| lines << [a, b] }
          lines << [pts.last, pts.first] if closed && pts.size > 2
        end
      end

      { solids: solids, lines: lines,
        report: { walls: walls.size, cols: cols.size, beams: beams.size, doors: n_door, windows: n_win } }
    end

    # ---------- 在 SketchUp 裡建立 ----------
    def build(model, plan, name, with_lines)
      mats = {
        wall: IDTools.material(model, 'ID_牆面', [236, 233, 226]),
        col: IDTools.material(model, 'ID_柱', [205, 200, 190]),
        beam: IDTools.material(model, 'ID_樑', [215, 205, 185]),
        glass: IDTools.material(model, 'ID_玻璃', [170, 205, 225])
      }
      mats[:glass].alpha = 0.35
      tags = { wall: 'ID_牆體', col: 'ID_柱', beam: 'ID_樑', glass: 'ID_窗' }

      root = model.active_entities.add_group
      root.name = name
      subs = {}
      plan[:solids].each do |sd|
        g = (subs[sd[:kind]] ||= begin
          sg = root.entities.add_group
          sg.name = { wall: '牆', col: '柱', beam: '樑', glass: '窗' }[sd[:kind]]
          sg.layer = IDTools.tag(model, tags[sd[:kind]])
          sg
        end)
        solid(g.entities, sd[:pts], sd[:z0], sd[:z1], mats[sd[:kind]], sd[:name])
      end
      if with_lines
        lg = root.entities.add_group
        lg.name = '平面圖 2D'
        lg.layer = IDTools.tag(model, 'ID_平面圖')
        plan[:lines].each do |a, b|
          next if Math.hypot(a[0] - b[0], a[1] - b[1]) < 0.05
          lg.entities.add_line(Geom::Point3d.new(a[0].cm, a[1].cm, 0), Geom::Point3d.new(b[0].cm, b[1].cm, 0))
        end
      end
      root
    end

    def solid(ents, pts, z0, z1, mat, name)
      g = ents.add_group
      clean = pts.each_with_object([]) { |p, a| a << p unless a.last && (a.last[0] - p[0]).abs < 0.01 && (a.last[1] - p[1]).abs < 0.01 }
      clean.pop if clean.size > 1 && (clean[0][0] - clean[-1][0]).abs < 0.01 && (clean[0][1] - clean[-1][1]).abs < 0.01
      return g.erase! if clean.size < 3
      face = g.entities.add_face(clean.map { |x, y| Geom::Point3d.new(x.cm, y.cm, z0.cm) })
      face.reverse! if face.normal.z < 0
      face.pushpull((z1 - z0).cm)
      g.name = name
      g.material = mat
      g
    rescue ArgumentError
      g.erase! if g && g.valid?
      nil
    end

    # ---------- 工具入口 ----------
    @last = { fh: 300, door_h: 210, sill: 90, head: 220, beam_deduct: 10,
              wall: 'WALL', col: 'COLUMN', beam: 'BEAM', beam_text: 'BEAM_TEXT',
              window: 'WINDOW', door: 'DOOR', lines: '是' }

    def tool
      path = UI.openpanel('選擇 DXF 平面圖（單位 cm）', '', 'DXF 檔|*.dxf||')
      return unless path
      l = @last
      prompts = ['樓板高 (地板到樓板底, cm)', '門高 (cm)', '窗台高 (cm)', '窗頂高 (cm)', '樑深扣除 (樓板厚, cm)',
                 '牆圖層', '柱圖層', '樑線圖層', '樑標註圖層', '窗圖層', '門圖層', '匯入 2D 參考線']
      defaults = [l[:fh], l[:door_h], l[:sill], l[:head], l[:beam_deduct],
                  l[:wall], l[:col], l[:beam], l[:beam_text], l[:window], l[:door], l[:lines]].map(&:to_s)
      lists = ['', '', '', '', '', '', '', '', '', '', '', '是|否']
      input = UI.inputbox(prompts, defaults, lists, 'DXF 平面圖自動建模') or return
      IDTools.run('DXF 自動建模') do |model|
        names = ->(v) { v.to_s.split(/[,，]/).map(&:strip).reject(&:empty?) }
        opts = {
          fh: IDTools.positive(input[0], '樓板高'), door_h: IDTools.positive(input[1], '門高'),
          sill: IDTools.num(input[2]), head: IDTools.positive(input[3], '窗頂高'),
          beam_deduct: IDTools.num(input[4]),
          layers: { wall: names.(input[5]), col: names.(input[6]), beam: names.(input[7]),
                    beam_text: names.(input[8]), window: names.(input[9]), door: names.(input[10]) }
        }
        raise ArgumentError, '窗頂要高於窗台' unless opts[:head] > opts[:sill]
        @last = { fh: opts[:fh], door_h: opts[:door_h], sill: opts[:sill], head: opts[:head],
                  beam_deduct: opts[:beam_deduct], wall: input[5], col: input[6], beam: input[7],
                  beam_text: input[8], window: input[9], door: input[10], lines: input[11] }
        pl = plan(parse(read_text(path)), opts)
        r = pl[:report]
        raise ArgumentError, "在圖層「#{input[5]}」找不到任何牆（封閉聚合線）" if r[:walls].zero?
        root = build(model, pl, File.basename(path, '.*'), input[11] == '是')
        UI.messagebox("完成：牆 #{r[:walls]}、柱 #{r[:cols]}、樑 #{r[:beams]}、門楣 #{r[:doors]}、窗 #{r[:windows]}\n\n" \
                      "半高牆、特殊高度的門窗請生成後手動調整。\n每次生成可按一次 Ctrl+Z 整個復原。")
        root
      end
    end
  end
end
