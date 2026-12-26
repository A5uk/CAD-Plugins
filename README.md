# HB CAD Tools / HB CAD 工具集

## Contents / 内容

| File 文件 | Commands 命令 | Purpose 作用 |
|---|---|---|
| `HBDWG.lsp` (v12) | `HBDWG`, `HBPP`, `HBFLAT` | Merge DWGs (optional subfolders / append mode), unify dimensions (auto-follows bend notes or material line on unbent flat plates), detect & bottom-align mixed-size frames on one line and top-align pure 1:1 laser-cutting flat patterns (`HB_FLAT_CUT`, stripping white dashed bend lines & hole `+` centermarks) + material lines (`HB_FLAT_TXT`) uniformly below them, mark warnings on non-plotting layers, export exact 1:1 contour `HBDWG_BOM.csv` / 合并 DWG（支持子文件夹与追加模式）、统一标注（无折弯平板自动跟随材质行字高且不误报）、识别不同大小图框并固定底部对齐、在图框下方统一顶端对齐复制纯净 1:1 激光切割展开图（自动过滤白色虚线折弯线与圆孔 `+` 中心符号线，并自动分入 `HB_FLAT_CUT` 切割层与 `HB_FLAT_TXT` 文字层）、在不打印图层标记图框与异常、导出精确 1:1 净轮廓 `HBDWG_BOM.csv` |
| `HBPDF.lsp` (v9) | `HBPDF` | Read `HB_PDF_FRAME` (or auto-detect mixed-size frames while ignoring `HB_FLAT_CUT` / `HB_FLAT_TXT`), natively publish one multi-page pure B&W borderless A4 PDF with real part-name bookmarks (`001_零件名`) without Python (or export split pages) / 优先读取 `HB_PDF_FRAME`（或独立识别大小混排图框并自动忽略下方 `HB_FLAT_CUT` / `HB_FLAT_TXT` 展开图），免 Python 原生直出带真实零件名书签（`001_零件名`）的高清纯黑白无边距 A4 多页 PDF（也支持逐页导出） |

**Encoding / 编码:** the `.lsp` files in the repository root are **GBK (ANSI)** — they load correctly in AutoCAD on a Chinese-locale Windows (or `LISPSYS = 0`), though GitHub will show Chinese comments garbled. The `utf8/` folder holds identical code in UTF-8 (with BOM) for reading, or for AutoCAD 2021+ (`LISPSYS = 1` / `2`) and non-Chinese locales.
仓库根目录的 `.lsp` 是 **GBK (ANSI)** 编码，适用于中文系统 AutoCAD（或 `LISPSYS = 0`），在 GitHub 上预览中文注释会显示乱码；`utf8/` 目录里是内容相同的 UTF-8（带 BOM）版本，方便阅读，或用于 AutoCAD 2021+（`LISPSYS = 1` / `2`）及其他语言系统。

## Requirements / 环境

- AutoCAD for Windows with Visual LISP and ActiveX. `HBDWG` may also work on ZWCAD / GstarCAD (unverified); AutoCAD LT is not guaranteed.
  AutoCAD (Windows)，需支持 Visual LISP 和 ActiveX。`HBDWG` 可能也能用于中望、浩辰（未验证）；不保证 AutoCAD LT。
- `HBPDF` automatically prefers `AutoCAD PDF (High Quality Print).pc3` (2400 DPI) and falls back to `DWG To PDF.pc3`, with `monochrome.ctb` / `monochrome.stb`.
  `HBPDF` 自动优先调用 `AutoCAD PDF (High Quality Print).pc3`（2400 DPI），缺失时自动回退 `DWG To PDF.pc3`，并自动适配 `monochrome.ctb` / `monochrome.stb`。
- Native multi-page PDF publishing (`Multi` mode) requires **no Python**. Optional `Split` mode still writes `merge_pdf.py` (compatible with `pypdf`, `PyPDF2`, or `PyMuPDF`).
  原生直出多页 PDF（`Multi` 模式）**无需 Python**；可选的 `Split` 逐页模式仍会生成 `merge_pdf.py`（兼容 `pypdf` / `PyPDF2` / `PyMuPDF`）。

Load with `APPLOAD` (no installation). To load automatically, add the file to the Startup Suite in the `APPLOAD` dialog.
用 `APPLOAD` 加载，无需安装；想每次自动加载，在 `APPLOAD` 窗口的“启动组”里添加。

## HBDWG — merge, unify & extract flat patterns / 合并图纸、统一标注并提取展开图

1. Open a blank metric drawing (or an existing drawing to append below it).
   新建一张空白公制图纸（若当前图纸非空，可选择追加到现有图形下方）。
2. `APPLOAD` → `HBDWG.lsp`, then type `HBDWG`.
3. Pick any one DWG in the folder; files are sorted naturally (`2.dwg` before `10.dwg`).
   选文件夹里任意一个 DWG，文件按自然顺序排列（`2.dwg` 排在 `10.dwg` 前）。
4. Prompts (remembered within the session) / 提示（会话内自动记住上次参数）:
   - `是否包含子文件夹中的 DWG [Yes/No] <No>` — include subfolders recursively. 是否递归包含子文件夹。
   - `标注字高 = 折弯注释字高 x <1.00>` — dimension text height = the drawing's own bend-note height × factor. 标注字高 = 该图折弯注释字高 × 倍数。
   - `每行放几张图 <5>` — drawings per row. 每行放几张图。
   - `在图框下方复制展开图 [Mat/Text/Geo/None] <Mat>`:
     - `Mat` (default): white-line flat pattern geometry + material/thickness/quantity line only (excludes bend lines, bend notes, dimensions, and title blocks). 默认模式：仅复制白线图形 + “材质/厚度/数量”文字行（自动过滤品红折弯线、折弯注释、标注与标题栏）。
     - `Text`: white-line geometry + all text/blocks inside the flat pattern + material line. 白线图形 + 展开图内文字与材质行。
     - `Geo`: white-line geometry only. 仅白线图形。
     - `None`: do not copy flat patterns. 不复制。
   - `检测到非1:1展开图时是否自动还原为1:1 [Yes/No] <Yes>` — scale non-1:1 flat patterns back to 1:1 based on nearby dimension `LinearScaleFactor`. 自动按展开图旁标注的比例因子还原为 1:1。
5. Check magenta markers on layer `HB_WARN` (non-plotting) and the exported `HBDWG_BOM.csv` in the source folder. One `U` undoes the whole merge.
   查看 `HB_WARN` 不打印图层上的洋红色异常标记，以及源文件夹中自动生成的 `HBDWG_BOM.csv` 明细表。一次 `U` 可撤销整个合并。

**What it does / 做了什么**

- Detects frames of any size or scale (including frames split by zone ticks or nested inside blocks), ignores hidden/frozen/`Defpoints` layers, and writes exact frame rectangles to the non-plotting layer `HB_PDF_FRAME` for seamless `HBPDF` export. 识别任意大小与比例的图框（支持被图幅分区刻度打断的边线与嵌套图块），忽略隐藏/冻结/`Defpoints` 图层干扰，并在不打印图层 `HB_PDF_FRAME` 上画出精确图框供 `HBPDF` 直通读取。
- Unifies dimensions (layer `HB_DIM`, color, font, arrows) while preserving values, tolerances, prefixes/suffixes, manual overrides, and decimal places. 统一标注样式，同时保留数值、公差、前后缀、手改文字和小数位。
- Strips frames/title blocks before tight geometric clustering so only the flat pattern view is copied below each frame (no viewport dependency, handles arc polylines and high-hole-count parts fast). 聚类前先剥离图框与标题栏，直接基于分解对象筛选复制（无视口盲区、兼容圆弧多段线、多孔图不卡顿）。
- Exports `HBDWG_BOM.csv` with file name, material, thickness, quantity, 1:1 unfolded width/height (mm), area (m²), scale factor, and status notes. 自动导出 `HBDWG_BOM.csv`，汇总文件名、材质、板厚、数量、1:1 展开宽高与面积、比例因子和状态备注。
- Renames incoming blocks/text styles/dim styles (`F<stamp>_<n>_…`, `BASE_…`) so files never overwrite each other; source files are never modified. 隔离同名图块与样式，绝不修改源文件。

### HBPP — manual dimension height match / 手动匹配标注字高

Run `HBPP`, click one bend note (text/MText/MLeader), then window-select the drawing's dimensions. Original dimension variables, active dimstyle, and locked layers are saved and restored automatically.
运行 `HBPP`，点选一条折弯注释（文字/多行文字/多重引线），再框选标注；自动保护并还原原图环境变量与锁定图层。

### HBFLAT — manual flat pattern extraction / 手动提取展开图

Run `HBFLAT`, pick a frame (or enter `P` for two corners), choose `Mat` (white lines + material line) or `All`, then window-select the flat pattern. Dimensions are filtered out automatically and their median `LinearScaleFactor` is suggested as the default 1:1 scale factor.
运行 `HBFLAT`，点选图框（或输入 `P` 两点框选），选择 `Mat`（仅白线+材质行）或 `All`，再框选展开图；自动过滤尺寸标注并读取比例因子作为默认 1:1 还原倍率。

## HBPDF — publish pure B&W A4 PDF / 纯黑白无边距 A4 PDF 导出

1. `APPLOAD` → `HBPDF.lsp`, then type `HBPDF`.
2. If `HB_PDF_FRAME` exists (from `HBDWG` v9+), press Enter to `Use` those exact frames directly; otherwise choose `Auto` (supports mixed-size frames & zone-split borders, automatically ignoring `HB_FLAT_CUT` / `HB_FLAT_TXT`) or `Manual` (two corners per frame, auto-tightened).
   若存在 `HBDWG` 生成的 `HB_PDF_FRAME` 图层，直接回车 `Use` 精准读取；也可切换 `Auto` 自动识别（自动忽略下方 `HB_FLAT_CUT` / `HB_FLAT_TXT` 展开图层）或 `Manual` 手动两点框选（自动收紧）。
3. Confirm the red preview frames and page order (top-to-bottom by row overlap, left-to-right within each row).
   确认红框预览及命令行中的编号顺序（按纵向重叠分行，大小图混排不串行）。
4. Prompts (remembered within the session) / 提示（会话内记住参数）:
   - `输出方式 [Multi原生直出多页PDF(免Python)/Split逐页独立PDF] <Multi>` — `Multi` publishes a single multi-page PDF natively via AutoCAD `-PUBLISH` (no Python needed; prompts to save if the DWG is unsaved, and auto-falls back to `Split` if unsupported). `Multi` 通过 AutoCAD 原生 `-PUBLISH` 一步直出多页 PDF（免 Python；未保存图纸会提示先保存，若当前版本不支持则自动回退到 `Split`）。
   - `纸张大小(无边距满幅) [A4/A3/A2/A1/A0/Auto自动] <A4>` — defaults to borderless `ISO_full_bleed_A4` (0mm hardware margin, auto portrait/landscape) so scaled drawings (e.g. 1:20 A4) are never mis-sized as A0. 默认锁定无边距满幅 A4（自动匹配横竖向），避免 1:20 等比例放大的 A4 图被误判成 A0 导致线条发虚。
   - `四边留白比例(%) <1.0>` — uniform margin around the frame (`1.0` ≈ 2.5mm on A4; `0` = edge-to-edge). 四边均匀微留白（默认 `1.0%` 约 2.5mm，`0` 为完全贴边）。
   - `最小线宽 (mm) <0.20>` — thin layers and `LWDEFAULT` are temporarily thickened and restored afterwards. 过细图层与默认线宽临时加粗，导出后还原。
5. Output: `<DWG名>.pdf` (in `Multi` mode) or `001.pdf, 002.pdf, …` + `merge_pdf.py` (in `Split` mode) inside `PDF_out\`. All RGB true-color objects are temporarily converted to pure black (ACI 7) during plotting and restored automatically afterwards.
   输出到 `PDF_out\` 目录；导出期间自动将图层、模型空间和图块内的 RGB 真彩色对象临时转为纯黑（ACI 7），关闭打印透明度防光栅化，导出完成后完整还原原色。

## Settings / 可调配置 (`HBDWG.lsp`)

Top of `HBDWG.lsp` exposes user settings:
`HBDWG.lsp` 顶部可直接修改以下配置：

- `*hb:flat-layers*` — source layer(s) for flat-pattern geometry (default `"0"`, comma-separated or `nil` for any layer). 展开图白线所在图层。
- `*hb:flat-white-only*` — `T` to keep white continuous cutting lines (ACI 7 + `CONTINUOUS`) only, excluding colored bend lines, white dashed/center bend lines, and circular-hole `+` centermarks. `T` 表示仅复制白色连续切割实线，自动排除彩色折弯线、白色虚线折弯线与圆孔 `+` 中心符号线。
- `*hb:flat-dest-layer*` — target layer for copied 1:1 laser-cutting flat patterns (default `"HB_FLAT_CUT"`, ACI 7; `nil` keeps original layer). 1:1 激光切割展开图副本目标图层（默认 `"HB_FLAT_CUT"`，方便激光切割软件一键按图层筛选）。
- `*hb:flat-txt-layer*` — target layer for copied material/thickness/quantity lines below frames (default `"HB_FLAT_TXT"`, ACI 3; `nil` follows `*hb:flat-dest-layer*`). 图框下方材质文字目标图层（默认 `"HB_FLAT_TXT"`，与切割轮廓自动分层）。
- `*hb:label-pat*` — wildcard pattern for the material/thickness/quantity line (default `"*/*MM/*,*MM*PCS*,*MM*件*"`). 材质/厚度/数量行通配格式。
- `*hb:bend-keys*` / `*hb:bend-ang*` — bend-note keywords and angle tokens (extensible for Thai or custom labels). 折弯注释关键词与角度特征（可自行补充泰语或缩写）。
- `*hb:draw-pdf-frame*`, `*hb:draw-warn*`, `*hb:export-bom*` — toggles for `HB_PDF_FRAME`, `HB_WARN`, and `HBDWG_BOM.csv`. 辅助层与明细表开关。

## Known limitations / 已知限制

- Model space only; paper-space layouts are not merged or exported. 只处理模型空间，布局不合并也不导出。
- Same-named layers across different merged files keep the first file's definition. 不同文件里同名图层，以第一个文件的定义为准。
- All merged files are assumed to use the same drawing units (`INSUNITS` auto-scaling is disabled during merge). 假定所有文件单位相同（合并时关闭按单位自动缩放）。
- Native multi-page PDF publishing (`Multi`) requires the current DWG to be saved on disk so `-PUBLISH` can read it. 原生直出多页 PDF 要求当前图纸已保存到磁盘。
