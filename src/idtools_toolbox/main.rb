# encoding: UTF-8
# 室內設計工具箱 — 牆體 / 系統櫃 / 天花板・踢腳板・線板 / DXF 自動建模（單位：cm）
require 'sketchup.rb'
require_relative 'dxf_import'

module IDTools
  extend self

  WALL_NAMES = {
    '南' => :s, 'S' => :s, '北' => :n, 'N' => :n,
    '東' => :e, 'E' => :e, '西' => :w, 'W' => :w
  }.freeze

  # 兩個工具共用的房間尺寸記憶
  @room = { w: 400.0, d: 300.0, h: 280.0, t: 12.0,
            ops: '南:40,90,0,210; 北:125,150,90,210' }

  # ---------- 共用小工具 ----------
  def num(str)
    s = str.to_s.strip.tr('０１２３４５６７８９．', '0123456789.')
    raise ArgumentError, "「#{str}」不是數字" unless s =~ /\A-?\d+(\.\d+)?\z/
    s.to_f
  end

  def positive(str, label)
    v = num(str)
    raise ArgumentError, "#{label} 必須大於 0" unless v > 0
    v
  end

  def material(model, name, rgb)
    m = model.materials[name] || model.materials.add(name)
    m.color = Sketchup::Color.new(*rgb)
    m
  end

  def tag(model, name)
    model.layers[name] || model.layers.add(name)
  end

  # 以 cm 建立方塊群組：起點 (x,y,z)，尺寸 w(X) d(Y) h(Z)
  def box(ents, x, y, z, w, d, h, name = nil, mat = nil)
    g = ents.add_group
    pts = [[x, y, z], [x + w, y, z], [x + w, y + d, z], [x, y + d, z]]
          .map { |p| Geom::Point3d.new(p.map(&:cm)) }
    f = g.entities.add_face(pts)
    f.reverse! if f.normal.z < 0
    f.pushpull(h.cm)
    g.name = name if name
    g.material = mat if mat
    g
  end

  # 解析開口字串：「南:40,90,0,210; 北:125,150,90,210」
  # 每段 = 牆面:距離, 寬度, 下緣高, 上緣高
  def parse_openings(str)
    result = Hash.new { |h, k| h[k] = [] }
    str.to_s.tr('；：，', ';:,').split(';').map(&:strip).reject(&:empty?).each do |item|
      wall, vals = item.split(':', 2)
      key = WALL_NAMES[wall.to_s.strip.upcase] || WALL_NAMES[wall.to_s.strip]
      raise ArgumentError, "開口「#{item}」的牆面要寫 南/北/東/西" unless key && vals
      nums = vals.split(',').map { |v| num(v) }
      raise ArgumentError, "開口「#{item}」要有 4 個數字：距離,寬,下緣,上緣" unless nums.size == 4
      off, w, b, t = nums
      raise ArgumentError, "開口「#{item}」寬度要大於 0" unless w > 0
      raise ArgumentError, "開口「#{item}」上緣要高於下緣" unless t > b && b >= 0
      result[key] << [off, w, b, t]
    end
    result
  end

  # 把一面牆切成方塊段：回傳 [[u0,u1,z0,z1], ...]
  def wall_segments(len, h, ops, label)
    segs = []
    cur = 0.0
    ops.sort_by(&:first).each do |off, w, b, t|
      raise ArgumentError, "#{label}牆的開口重疊或超出起點" if off < cur - 1e-6
      raise ArgumentError, "#{label}牆的開口超出牆長" if off + w > len + 1e-6
      raise ArgumentError, "#{label}牆的開口高於牆高" if t > h + 1e-6
      segs << [cur, off, 0.0, h] if off > cur + 1e-6
      segs << [off, off + w, 0.0, b] if b > 1e-6
      segs << [off, off + w, t, h] if t < h - 1e-6
      cur = off + w
    end
    segs << [cur, len, 0.0, h] if cur < len - 1e-6
    segs
  end

  # 線段扣除區間（給踢腳板避開門洞）
  def subtract_spans(a, b, cuts)
    spans = [[a, b]]
    cuts.each do |c0, c1|
      spans = spans.flat_map do |s0, s1|
        next [[s0, s1]] if c1 <= s0 || c0 >= s1
        out = []
        out << [s0, c0] if c0 > s0 + 1e-6
        out << [c1, s1] if c1 < s1 - 1e-6
        out
      end
    end
    spans
  end

  def run(title)
    model = Sketchup.active_model
    model.start_operation(title, true)
    result = yield(model)
    model.commit_operation
    if result.is_a?(Sketchup::Group)
      model.selection.clear
      model.selection.add(result)
      model.active_view.zoom(result)
    end
    result
  rescue ArgumentError => e
    model.abort_operation if model
    UI.messagebox("輸入有誤：#{e.message}")
    nil
  rescue StandardError => e
    model.abort_operation if model
    UI.messagebox("發生錯誤：#{e.class}: #{e.message}\n\n請到 GitHub Issues 回報：https://github.com/CnpNick/sketchup-idtools-toolbox/issues")
    nil
  end

  # ---------- 1. 牆體產生器 ----------
  def wall_tool
    r = @room
    prompts = ['室內長 X (cm)', '室內寬 Y (cm)', '牆高 (cm)', '牆厚 (cm)', '地板厚 (cm，0=不做)',
               '門窗開口（牆:距離,寬,下緣,上緣；分號隔開）']
    defaults = [r[:w], r[:d], r[:h], r[:t], 0, r[:ops]].map(&:to_s)
    input = UI.inputbox(prompts, defaults, '牆體產生器') or return
    run('牆體產生器') do |model|
      w = positive(input[0], '室內長')
      d = positive(input[1], '室內寬')
      h = positive(input[2], '牆高')
      t = positive(input[3], '牆厚')
      slab = num(input[4])
      ops = parse_openings(input[5])
      @room = { w: w, d: d, h: h, t: t, ops: input[5] }

      wall_m = material(model, 'ID_牆面', [235, 232, 225])
      floor_m = material(model, 'ID_地板', [170, 125, 80])
      room = model.active_entities.add_group
      room.name = format('房間 %gx%g', w, d)
      room.layer = tag(model, 'ID_牆體')
      ents = room.entities

      box(ents, -t, -t, -slab, w + 2 * t, d + 2 * t, slab, '地板', floor_m) if slab > 0

      rot = Geom::Transformation.rotation(ORIGIN, Z_AXIS, 90.degrees)
      walls = {
        s: ['南', w + 2 * t, t, Geom::Transformation.translation([-t.cm, -t.cm, 0])],
        n: ['北', w + 2 * t, t, Geom::Transformation.translation([-t.cm, d.cm, 0])],
        w: ['西', d, 0, rot],
        e: ['東', d, 0, Geom::Transformation.translation([(w + t).cm, 0, 0]) * rot]
      }
      walls.each do |key, (label, len, shift, tr)|
        local_ops = ops[key].map { |o, ow, b, tp| [o + shift, ow, b, tp] }
        wg = ents.add_group
        wg.name = "#{label}牆"
        wall_segments(len, h, local_ops, label).each do |u0, u1, z0, z1|
          box(wg.entities, u0, 0, z0, u1 - u0, t, z1 - z0, nil, wall_m)
        end
        wg.transform!(tr)
      end
      room
    end
  end

  # ---------- 2. 系統櫃產生器 ----------
  def cabinet_tool
    prompts = ['寬 (cm)', '深 (cm)', '高 (cm)', '板厚 (cm)', '踢腳高 (cm，0=無)',
               '層板數', '門片數 (0=開放櫃)', '背板厚 (cm)', '門縫 (cm)']
    defaults = %w[90 60 240 1.8 10 4 2 0.6 0.3]
    input = UI.inputbox(prompts, defaults, '系統櫃產生器') or return
    run('系統櫃產生器') do |model|
      w = positive(input[0], '寬')
      d = positive(input[1], '深')
      h = positive(input[2], '高')
      t = positive(input[3], '板厚')
      kick = num(input[4])
      n = num(input[5]).to_i
      m = num(input[6]).to_i
      bk = positive(input[7], '背板厚')
      gap = num(input[8])
      raise ArgumentError, '寬度要大於兩片側板' unless w > 2 * t
      raise ArgumentError, '深度要大於背板厚' unless d > bk
      raise ArgumentError, '高度不足' unless h > kick + 2 * t
      raise ArgumentError, '層板數、門片數不能是負數' if n < 0 || m < 0

      body_m = material(model, 'ID_櫃體', [225, 215, 195])
      door_m = material(model, 'ID_門片', [250, 250, 248])
      cab = model.active_entities.add_group
      cab.name = format('系統櫃 %gx%gx%g', w, d, h)
      cab.layer = tag(model, 'ID_櫃體')
      e = cab.entities
      iw = w - 2 * t

      box(e, 0, 0, 0, t, d, h, '左側板', body_m)
      box(e, w - t, 0, 0, t, d, h, '右側板', body_m)
      box(e, t, 0, kick, iw, d - bk, t, '底板', body_m)
      box(e, t, 0, h - t, iw, d - bk, t, '頂板', body_m)
      box(e, t, d - bk, kick, iw, bk, h - kick, '背板', body_m)
      box(e, t, 5, 0, iw, t, kick, '踢腳板', body_m) if kick > 0 && d > 5 + t

      if n > 0
        inner = h - kick - 2 * t
        space = (inner - n * t) / (n + 1)
        raise ArgumentError, '層板太多，放不下' unless space > 0
        setback = m > 0 ? 2.0 : 0.0
        (1..n).each do |i|
          z = kick + t + i * space + (i - 1) * t
          box(e, t, setback, z, iw, d - bk - setback, t, "層板#{i}", body_m)
        end
      end

      if m > 0
        dw = (w - (m + 1) * gap) / m
        dh = h - kick - 2 * gap
        raise ArgumentError, '門片數太多' unless dw > 0 && dh > 0
        (0...m).each do |i|
          x = gap + i * (dw + gap)
          box(e, x, -t, kick + gap, dw, t, dh, "門片#{i + 1}", door_m)
        end
      end
      cab
    end
  end

  # ---------- 3. 天花板 / 踢腳板 / 線板 ----------
  def finish_tool
    r = @room
    prompts = ['室內長 X (cm)', '室內寬 Y (cm)', '天花板高度 (cm，0=不做)', '天花板厚 (cm)',
               '踢腳板高 (cm，0=不做)', '踢腳板厚 (cm)', '線板高 (cm，0=不做)', '線板深 (cm)',
               '線板頂端高度 (cm)', '門窗開口（踢腳板會避開門洞）']
    defaults = [r[:w], r[:d], r[:h] - 20, 1.2, 8, 1.2, 0, 3, r[:h] - 20, r[:ops]].map(&:to_s)
    input = UI.inputbox(prompts, defaults, '天花板 / 踢腳板 / 線板') or return
    run('天花板踢腳板線板') do |model|
      w = positive(input[0], '室內長')
      d = positive(input[1], '室內寬')
      ch = num(input[2]); ct = num(input[3])
      bh = num(input[4]); bt = num(input[5])
      mh = num(input[6]); md = num(input[7]); mtop = num(input[8])
      ops = parse_openings(input[9])

      fin_m = material(model, 'ID_天花', [248, 248, 245])
      trim_m = material(model, 'ID_踢腳線板', [90, 80, 70])
      grp = model.active_entities.add_group
      grp.name = '天花板・踢腳板・線板'
      grp.layer = tag(model, 'ID_天花裝修')
      e = grp.entities

      box(e, 0, 0, ch, w, d, ct, '天花板', fin_m) if ch > 0 && ct > 0

      # 門洞位置（只看下緣 = 0 的開口），座標同牆體產生器：南北牆從西側量，東西牆從南側量
      doors = ->(k) { ops[k].select { |_, _, b, _| b <= 1e-6 }.map { |o, ow, _, _| [o, o + ow] } }

      if bh > 0 && bt > 0
        subtract_spans(0, w, doors.(:s)).each { |a, b| box(e, a, 0, 0, b - a, bt, bh, '踢腳板-南', trim_m) }
        subtract_spans(0, w, doors.(:n)).each { |a, b| box(e, a, d - bt, 0, b - a, bt, bh, '踢腳板-北', trim_m) }
        subtract_spans(bt, d - bt, doors.(:w)).each { |a, b| box(e, 0, a, 0, bt, b - a, bh, '踢腳板-西', trim_m) }
        subtract_spans(bt, d - bt, doors.(:e)).each { |a, b| box(e, w - bt, a, 0, bt, b - a, bh, '踢腳板-東', trim_m) }
      end

      if mh > 0 && md > 0
        z = mtop - mh
        box(e, 0, 0, z, w, md, mh, '線板-南', trim_m)
        box(e, 0, d - md, z, w, md, mh, '線板-北', trim_m)
        box(e, 0, md, z, md, d - 2 * md, mh, '線板-西', trim_m)
        box(e, w - md, md, z, md, d - 2 * md, mh, '線板-東', trim_m)
      end
      grp
    end
  end

  def help
    UI.messagebox(<<~TXT)
      室內設計工具箱（單位 cm）

      座標：室內西南角 = 原點，X 向東、Y 向北。
      門窗開口格式：牆面:距離,寬,下緣,上緣
        南、北牆：距離從西側室內牆面量
        東、西牆：距離從南側室內牆面量
        例：南:40,90,0,210; 北:125,150,90,210
        （下緣 0 = 門；下緣 > 0 = 窗）

      系統櫃生成在原點，正面朝南 (-Y)，生成後已選取，可直接用移動工具擺放。
      DXF 自動建模：選 AutoCAD 匯出的 DXF（cm），依圖層
        WALL / COLUMN / BEAM / BEAM_TEXT / WINDOW / DOOR 自動建牆、柱、樑、門楣、窗。
        樑標註寫成「(60x80)」＝寬 60、深 80。

      每次生成都可以按一次 Ctrl+Z 整個復原。
    TXT
  end

  unless file_loaded?(__FILE__)
    menu = UI.menu('Extensions').add_submenu('室內設計工具箱')
    menu.add_item('牆體產生器') { wall_tool }
    menu.add_item('系統櫃產生器') { cabinet_tool }
    menu.add_item('天花板 / 踢腳板 / 線板') { finish_tool }
    menu.add_item('DXF 平面圖自動建模') { DXFImport.tool }
    menu.add_separator
    menu.add_item('使用說明') { help }
    file_loaded(__FILE__)
  end
end
