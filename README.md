# 室內設計工具箱 Interior Design Toolbox for SketchUp

[English](#english) · [中文](#中文)

---

## 中文

一個免費、開源的 SketchUp 外掛，幫室內設計師快速建出常用的基本模型。所有尺寸都用 **公分 (cm)**。

### 功能

| 工具 | 說明 |
|---|---|
| **牆體產生器** | 輸入室內長寬、牆高、牆厚，一次建好四面牆，可選擇加地板。門窗開口會直接挖好。 |
| **系統櫃產生器** | 輸入寬深高、板厚、踢腳高、層板數、門片數，產生完整櫃體（側板、頂底板、背板、層板、門片）。 |
| **天花板 / 踢腳板 / 線板** | 依房間尺寸產生天花板、踢腳板（自動避開門洞）和線板。 |
| **DXF 平面圖自動建模** | 選一個 AutoCAD 匯出的 DXF 平面圖，依圖層自動建好牆、柱、樑、門楣、窗（含落地窗），還可以匯入 2D 參考線。 |

- 每個物件都是獨立群組，並放在各自的標籤（ID_牆體、ID_櫃體、ID_天花裝修）
- 每次生成都可以按一次 `Ctrl+Z` 整個復原
- 牆體和天花板工具會共用上一次輸入的房間尺寸

### 安裝

1. 到 [Releases](https://github.com/CnpNick/sketchup-idtools-toolbox/releases) 下載最新的 `idtools_toolbox.rbz`
2. SketchUp →「延伸程式」→「Extension Manager」→「安裝延伸程式」，選擇剛下載的 `.rbz`
3. 安裝完成後，在「延伸程式 → 室內設計工具箱」就能看到三個工具

手動安裝：把 `src/` 裡的 `idtools_toolbox.rb` 和 `idtools_toolbox/` 資料夾複製到
`%APPDATA%\SketchUp\SketchUp 2025\SketchUp\Plugins`，重新開啟 SketchUp。

### 使用說明

**座標**：室內西南角是原點，X 向東、Y 向北。

**門窗開口格式**：`牆面:距離,寬,下緣,上緣`，多個開口用分號隔開。

- 南、北牆：距離從西側室內牆面量起
- 東、西牆：距離從南側室內牆面量起
- 下緣 = 0 是門，下緣 > 0 是窗

範例：`南:40,90,0,210; 北:125,150,90,210`
→ 南牆距西牆 40 cm 有一扇 90 寬、210 高的門；北牆距西牆 125 cm 有一扇 150 寬、窗台 90、上緣 210 的窗。

**DXF 平面圖自動建模**

1. 在 AutoCAD 把平面圖存成 **DXF（ASCII）**，單位用 cm。
2. 圖層命名（可以在對話框裡改成你自己的圖層名稱，多個用逗號隔開）：

| 圖層 | 畫法 | 會建出 |
|---|---|---|
| `WALL` | 牆用封閉聚合線 | 牆（地板到樓板） |
| `COLUMN` | 柱用封閉聚合線 | 柱 |
| `BEAM` + `BEAM_TEXT` | 樑邊線 + 文字「(60x80)」放在樑範圍內 | 寬 60、深 80 的樑 |
| `WINDOW` | 窗框用封閉矩形，放在牆的缺口裡 | 窗台、窗楣、玻璃；窗框跟牆一樣厚會當成落地窗 |
| `DOOR` | 門圖塊、門弧放在牆的缺口裡 | 門楣（門高到樓板） |

3. 對話框輸入樓板高、門高、窗台、窗頂、樑深扣除（樓板厚）。
4. 生成後半高牆、特殊高度的門窗請手動調整。

**系統櫃** 會生成在原點，正面朝南 (−Y)。生成後已經選取，可以直接用移動工具擺放。

### 支援版本

在 SketchUp 2025（Windows 11）上開發與測試。其他版本應該也能用，歡迎回報。

### 回報問題 / 參與開發

- 發現錯誤或有功能建議：請開 [Issue](https://github.com/CnpNick/sketchup-idtools-toolbox/issues)
- 想一起改進：歡迎 Fork 後送 Pull Request

### 規劃中的功能

- 門、窗元件
- 更多系統櫃樣式（抽屜、吊櫃、高低櫃）
- 常用家具模組

### 自己打包 .rbz

```bash
cd src && zip -r ../idtools_toolbox.rbz idtools_toolbox.rb idtools_toolbox
```

### 授權

[MIT License](LICENSE) © 2026 Shu Heng Lin

---

## English

A free, open-source SketchUp extension that helps interior designers quickly build common base geometry. All dimensions are in **centimetres (cm)**. The UI is currently in Traditional Chinese.

### Features

- **Wall generator** – four walls from interior length/width, wall height and thickness, with optional floor slab; door and window openings are cut automatically.
- **System cabinet generator** – full carcass from width/depth/height, panel thickness, kick height, number of shelves and doors (sides, top/bottom, back, shelves, doors).
- **Ceiling / baseboard / crown moulding** – generated from the room size; baseboards skip door openings.
- **DXF floor-plan import** – reads an AutoCAD DXF (cm) and builds walls, columns, beams (from `BEAM` lines + `(WxD)` labels), door lintels and windows (incl. full-height glazing) by layer: `WALL`, `COLUMN`, `BEAM`, `BEAM_TEXT`, `WINDOW`, `DOOR` (layer names are configurable).

Every generated object is its own group on its own tag, and each run can be undone with a single `Ctrl+Z`.

### Install

Download `idtools_toolbox.rbz` from [Releases](https://github.com/CnpNick/sketchup-idtools-toolbox/releases), then in SketchUp open **Extensions → Extension Manager → Install Extension** and pick the file. The tools appear under **Extensions → 室內設計工具箱**.

### Opening syntax

`wall:offset,width,bottom,top`, separated by `;`. Walls are 南/北/東/西 or S/N/E/W. Offsets on S/N walls are measured from the west interior face, on E/W walls from the south interior face. Bottom = 0 means a door.

Example: `S:40,90,0,210; N:125,150,90,210`

### Contributing

Issues and pull requests are welcome.

### License

[MIT](LICENSE) © 2026 Shu Heng Lin
