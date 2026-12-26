# Changelog / 更新日志

`HBDWG` v1–v7 and `HBPDF` v1–v5 were developed with Claude in December 2026. `HBDWG` v8–v12 and `HBPDF` v6–v9 were iterated with Gemini / Antigravity, verified in live AutoCAD sessions, and co-optimized end-to-end with `SheetMetalAutoDrawAddin` v3.7.
`HBDWG` v1–v7 与 `HBPDF` v1–v5 由 Claude 于 2026 年 12 月编写；`HBDWG` v8–v12 与 `HBPDF` v6–v9 由 Gemini / Antigravity 根据真实 AutoCAD 实测反馈持续迭代，并与 SolidWorks 钣金自动出图插件 `SheetMetalAutoDrawAddin` v3.7 完成双端协同打通。

## HBDWG.lsp

### v12
- **Co-optimized** with `SheetMetalAutoDrawAddin` v3.7: checks effective linetype across both entity and layer (`hb:eff-ltype` / `hb:cont-p`) so white `CENTER` / `DASHED` / `PHANTOM` bend lines from SolidWorks are never copied into the 1:1 laser-cutting flat pattern below the frame (while keeping upper engineering frames untouched). 与 SolidWorks 钣金自动出图插件 v3.7 双端协同优化：新增实体+图层双重有效线型判定，彻底过滤 SolidWorks 导出的白色虚线/中心线折弯线，确保下方 1:1 激光展开图无折弯线混入（上方工程图框原样保留）。
- **Added** circular-hole `+` centermark crosshair filtering (`hb:centermark-line-p`) in both `HBDWG` and `HBFLAT` (`Mat` mode), preventing SolidWorks continuous white centermarks inside holes from causing extra laser pierces in CypCut. 新增圆孔/圆盘圆心 `+` 中心符号线几何识别过滤（含中心十字与穿出圆周的延伸短线），杜绝激光切割软件产生多余穿孔。
- **Added** automatic layer separation below frames: 1:1 cutting contours are placed on `HB_FLAT_CUT` (White, Continuous) and material/thickness/quantity text on `HB_FLAT_TXT` (Green), allowing one-click layer import in laser software as well as one-drag window selection. 图框下方自动分图层：1:1 切割轮廓归入 `HB_FLAT_CUT` 图层（白线），材质行归入 `HB_FLAT_TXT` 图层（绿字），既可一拉框选，也可在激光软件中按 `HB_FLAT_CUT` 图层一键只导切割线。
- **Improved** multi-line `FlatMetaNote` parsing (`hb:extract-label-line`), zero-text 2-view flat-plate fallback (`<= 2` view clusters or `"激光下料"` process keyword), `TextOverride` preservation across style switching (`hb:fix-dim`), and exact `1:1` copied-contour bounding-box measurement (`*hb:last-cut-box*`) for `HBDWG_BOM.csv`. 支持首行带零件名的双行材质注释解析、无材质行 2 视图平板兜底识别、尺寸样式切换强保护自定义前缀（如 `4-Phi5.2` / `腰孔`），以及 `HBDWG_BOM.csv` 直接采用 1:1 净切割轮廓实测宽高。

### v11
- **Fixed** unbent flat-plate drawings (2-view drawings without bend notes): dimension text height now prioritizes the material/thickness/quantity line height (`*hb:lbl-h*`) when no bend notes exist (instead of falling back to all-text median diluted by small title-block labels), and suppresses false-positive `HB_WARN` boxes on valid flat-plate drawings. 适配无折弯平面件（无折弯注释 2 视图）：无折弯注释但存在“材质/厚度/数量”行时，标注字高优先跟随材质行字高（避免被标题栏小表头文字拉小），且不再误报 `HB_WARN` 洋红异常框。
- **Improved** 1:1 scale-factor sampling (`hb:flat-find`): prioritizes dimensions directly touching the flat pattern (`<= 6%` span) before falling back to the wider neighborhood, preventing adjacent independent-scale section views (`A-A` / `B-B`) from skewing the flat-pattern 1:1 scale median. 优化 1:1 比例因子采样：优先取紧贴展开图自身（6% 跨度内）的标注比例因子，杜绝邻近独立放大剖视图串扰中位数。
- **Improved** `HBDWG_BOM.csv` thickness parsing: automatically strips leading `T=` / `T:` prefixes (e.g. `T=1.5mm` -> `1.5mm`). 优化 `HBDWG_BOM.csv` 板厚列解析：自动去除 `T=` 前缀。

### v10
- **Fixed** flat-pattern recognition on unbent flat laser-cut parts (e.g. curved plates with 2D view + 3D isometric view): replaced flat label distance bonus with continuous distance + horizontal alignment (X-overlap) scoring, added nearby-dimension and 2D circle/orthogonal-edge bonuses, and penalized 3D isometric projections (ellipses/splines without true circles), preventing the 3D isometric view from being copied instead of the 2D flat view. 修复无折弯平板零件误抓 3D 等轴测图问题：改用材质行精确距离 + 水平正对重叠加分，增加附近尺寸标注与 2D 真圆/正交边加分，并对含椭圆/样条且无真圆的 3D 等轴测投影扣分，稳抓 2D 展开视图。
- **Changed** row alignment workflow: removed the frame-alignment prompt and locked every row to **frame bottom-aligned** on one horizontal baseline with all copied flat patterns (+ material lines) **top-aligned** along a single unified horizontal line below it, creating a clean gap for one-drag batch selection. 简化交互并优化排版：取消图框对齐方式询问，固定每行所有 DWG 图框底部对齐同一基准线，下方所有展开图与材质行统一顶端对齐到同一水平线，两类之间留出笔直空白带，方便一次拉框全选。

### v9
- **Rewritten** frame detection: merges collinear horizontal/vertical segments (supporting frames broken by zone ticks), traverses nested blocks with 2D affine transforms, supports legacy `POLYLINE`, removes the fixed `100` minimum-size cutoff, and validates frames by visible-entity coverage (≥ 55%) so small frames are never missed and interior views in large assembly drawings are never mistaken for frames. 重写图框识别：支持共线边线合并（兼容图幅分区刻度打断边线）、支持嵌套图块仿射变换解析与旧式 `POLYLINE`，取消固定 `100` 尺寸下限，改用“可见图元覆盖率 ≥ 55%”校验，小图框不漏检、大图内部视图不误认。
- **Fixed** phantom extents from off/frozen/`Defpoints` layers or stray points that caused huge empty bounding boxes around small drawings. 修复隐藏/冻结/`Defpoints` 图层及幽灵点导致小图纸外框异常庞大的问题。
- **Rewritten** flat-pattern detection: strips frame borders, zone ticks, and title blocks before tight geometric-only clustering (0.5% tolerance, no text bridging), and only absorbs interior clusters (≥ 60% overlap) so frames and neighboring views are never copied with the flat pattern. 重写展开图识别：聚类前先剔除图框边线、分区刻度与标题栏，文字不再参与桥接，仅向内吸收孔洞与折弯线，彻底解决整张图框和周边视图被一起复制的问题。
- **Added** default `Mat` mode (white lines + material/thickness/quantity line only, filtering out colored bend lines, bend notes, and dimensions); `HBFLAT` updated with `Mat / All` mode as well. 新增默认 `Mat` 模式（仅复制白色线条图形 + 材质/厚度/数量文字，自动排除品红折弯线、折弯注释与标注）；`HBFLAT` 同步支持 `Mat / All`。
- Verified in a live AutoCAD session (5 mixed-size drawings merged cleanly). 已在真实 AutoCAD 中通过 5 张大小混排图纸实测。

### v8
- **Fixed** viewport-clipping bug in flat-pattern copy by filtering exploded objects directly instead of using `ssget "_W"`; fixed arc-bulge `LWPOLYLINE` bounding boxes; replaced `O(N²)` sorting/clustering steps with `O(N log N)` stable sorting and linear grouping for high-hole-count drawings. 修复 `ssget "_W"` 视口盲区、含圆弧多段线外框偏小及多孔图卡顿（改为 `O(N log N)` 稳定排序与线性归堆）。
- **Fixed** natural file sorting (`2.dwg` before `10.dwg`), case-insensitive `\H`/`\h` and `\P` parsing, `MULTILEADER` support in flat-pattern detection, and full environment/locked-layer save & restore in `HBPP`. 修复自然排序、多行文字格式码大小写、多重引线兼容，以及 `HBPP` 环境变量与锁定图层还原。
- **Added** 1:1 flat-pattern scale detection and automatic scaling (anchored at top-center to prevent frame overlap), non-plotting `HB_PDF_FRAME` & `HB_WARN` visual overlay layers, automatic `HBDWG_BOM.csv` export, manual `HBFLAT` command, recursive subfolder merge, non-empty drawing append mode, session parameter memory, and top-of-file configuration for bend keywords (`*hb:bend-keys*`) and target layer. 新增 1:1 比例检测与自动还原、不打印辅助层 `HB_PDF_FRAME` / `HB_WARN`、自动导出 `HBDWG_BOM.csv`、手动提取命令 `HBFLAT`、子文件夹递归、追加合并、会话参数记忆与折弯关键词配置。

### v7
- **Changed** flat-pattern copy now takes geometry only from layer `0` (configurable via `*hb:flat-layers*`; falls back to all layers if layer `0` has nothing in that region, and the file is listed). 变更：展开图副本的图形只取图层 `0`（可用 `*hb:flat-layers*` 修改；该区域图层 `0` 上没有时改为全部图层，并在结尾列出）。
- **Added** the material/thickness/quantity line (e.g. `SUS304/1.5mm/2PCS`, recognized by the format `*/*MM/*`, configurable via `*hb:label-pat*`) is copied together with the flat pattern in `Text` mode. 新增：`Text` 模式下一起复制“材质/厚度/数量”那行文字（按格式 `*/*MM/*` 识别，可用 `*hb:label-pat*` 修改）。
- **Added** drawings without bend notes: the flat pattern is located as the group nearest to the material line. 新增：没有折弯注释的图，用离材质行最近的一堆来定位展开图。
- Files whose region has nothing to copy are listed. 区域里没有可复制对象的文件会列出来。

### v6
- **Added** flat-pattern (展开图) recognition and copy: the group of geometry/text/blocks that contains the bend notes (excluding the frame) is found, and a copy of it is placed centered below the frame. New prompt `Text / Geo / None` (geometry + text, geometry only, no copy). Dimensions are not copied; the original is untouched; the row layout reserves room for the copies. 新增：展开图识别与复制——找出包含折弯注释的那一堆内容（不含图框），复制一份居中放在图框下方；新增提示 `Text / Geo / None`；不复制尺寸标注，原图不动，排版时为副本留出空间。
- Files where no flat pattern is found are listed at the end. 没找到展开图的文件会在结尾列出。

### v5
- **Added** per-file frame detection; frames are aligned on one horizontal line with a `Top / Bottom / Center` choice, and file names sit at one height above the row. 新增：逐个文件识别图框，可选顶边/底边/中线对齐到同一条水平线，文件名在每行的同一高度。
- **Changed** rows are now laid out after each row's content extents are known, so rows cannot overlap. 改为按每一行的实际范围排版，行与行不再重叠。
- Files whose frame is not found are aligned by their overall extents and listed at the end. 没识别到图框的文件按整体外框对齐，并在结尾列出。

### v4
- **Changed** each drawing's dimension text height now follows that drawing's own bend notes (median, × a factor you enter) instead of one fixed height, so it fits each frame's scale. 改为每张图的标注字高跟随该图自己的折弯注释（取中位数，再乘以输入的倍数），不再统一成固定字高。
- **Changed** decimal places are preserved instead of being rounded; absolute `\H` height codes inside dimension text overrides are stripped. 保留各标注原有小数位；去掉标注文字覆盖里写死的 `\H` 字高。
- **Added** `HBPP` (manual match). 新增 `HBPP` 手动匹配。
- **Removed** `HBTY` (from v3) — forcing everything to one height was the wrong approach. 移除 v3 的 `HBTY`（统一成同一字高的做法是错的）。

### v3
- **Added** `HBTY`: unify dimensions and bend notes to one text height, also inside blocks. 新增 `HBTY`：把标注和折弯注释统一成同一字高（含图块内部）。
- Superseded by v4. 已被 v4 取代。

### v2
- **Fixed** same-named blocks, text styles and dimension styles in different files overwrote each other (text out of the frame, wrong notes/tables, and possibly wrong dimension values). They are now renamed per file. 修复：不同文件里同名图块/文字样式/标注样式互相覆盖的问题（文字跑出图框、说明或表格串图，甚至尺寸数值可能显示错误），现在逐个文件改名隔离。
- **Added** refusal to run in a non-empty drawing; one undo mark for the whole merge. 新增：非空白图纸拒绝运行；整个合并可一次撤销。

### v1
- Initial version: merge a folder of DWGs into a grid, label each with its file name, unify all dimensions to one fixed style and height. 初版：把文件夹里的 DWG 合并成网格并标注文件名，所有标注统一成固定样式和字高。
- Known issue: name collisions (fixed in v2). 已知问题：同名冲突（v2 修复）。

## HBPDF.lsp

### v9
- **Improved** standalone `Auto` frame detection and `Manual` frame tightening to ignore `HB_FLAT_CUT` and `HB_FLAT_TXT` layers, ensuring rectangular 1:1 flat plates placed below frames can never be misdetected as drawing frames. 图框自动识别与手动框收紧自动排除 `HB_FLAT_CUT` 与 `HB_FLAT_TXT` 图层，彻底杜绝图框下方的矩形 1:1 平板展开图被误识别为图框。
- **Added** real part-name PDF bookmarks (`001_零件名`) in native `-PUBLISH` multi-page PDF output (`hp:frame-title`) by reading the filename title placed above each frame by `HBDWG` (and displaying it during the red-box preview). 原生多页 PDF 直出自动读取每个图框上方的零件名标题，生成 `001_零件名` 书签（红框预览时同步显示每页对应的零件名）。

### v8
- **Changed** default paper size to borderless `A4` (`ISO_full_bleed_A4`, auto portrait/landscape) so scaled A4 drawings (e.g. 1:20) are never mis-selected as A0 (which diluted lineweights in full-page view); default minimum lineweight tuned to `0.20` mm. 默认纸张锁定无边距满幅 `A4`（自动区分横竖版），彻底解决 1:20 等大比例 A4 图被误判成 A0 导致全屏预览线条发虚的问题；默认最小线宽调优为 `0.20` mm。
- **Added** pure black-and-white enforcement: auto-selects `monochrome.ctb` or `monochrome.stb` by `PSTYLEMODE`, temporarily converts RGB true-color layers, model-space entities, and block entities to ACI 7 pure black during plotting and restores original colors afterwards. 新增强制纯黑白保障：按图纸模式自动选用 `monochrome.ctb` / `monochrome.stb`，导出前临时将图层、模型空间和图块内的 RGB 真彩色对象转为纯黑（ACI 7），导出后完整还原原色。
- **Changed** plotter driver preference to `AutoCAD PDF (High Quality Print).pc3` (falling back to `DWG To PDF.pc3`), raised DSD vector resolution to 2400 DPI, and disabled `PlotTransparency` to prevent rasterization blur. 自动优先选用 2400 DPI 的 `AutoCAD PDF (High Quality Print).pc3` 驱动，DSD 矢量分辨率提至 2400 DPI，并强制关闭打印透明度防止光栅化变糊。

### v7
- **Added** Python-free native multi-page PDF publishing (`Multi` mode, default) using AutoCAD `-PUBLISH` with temporary named page setups (`HB_PS_*`) and a generated DSD manifest (`Type=6`), automatically cleaned up after export; auto-falls back to `Split` mode if unsupported. 新增免 Python 原生直出多页 PDF（默认 `Multi` 模式），通过临时命名页面设置与 `-PUBLISH` 一步生成单份多页 PDF 并在导出后自动清理；不支持时自动回退到 `Split` 逐页模式。
- **Fixed** excessive white margins by preferring borderless `ISO_full_bleed_A0`–`A4` media (0mm hardware margin) plus a configurable uniform margin percentage (default `1.0%` ≈ 2.5mm on A4). 修复白边过大问题：优先选用 0mm 硬件边距的 `ISO_full_bleed_A*` 满幅纸张，并新增四边均匀留白比例设置（默认 `1.0%`）。

### v6
- **Added** direct integration with `HBDWG` v9: detects exact frames on the non-plotting `HB_PDF_FRAME` layer (`Use / Auto / Manual`). 新增与 `HBDWG` v9 无缝直通：优先读取 `HB_PDF_FRAME` 图层上的精确图框。
- **Rewritten** standalone frame detector with collinear segment merging, nested block traversal, visibility filtering (ignoring hidden/frozen/`Defpoints`/`HB_WARN`), and interior-entity density filtering to exclude empty flat-pattern rectangles. 重写独立图框识别引擎，支持共线边线合并、嵌套图块、隐藏层过滤与图元密度筛选。
- **Fixed** mixed-size frame page ordering by grouping rows via vertical interval overlap instead of fixed median-height tolerance; added paper-size selector, session parameter memory, `LWDEFAULT` thickening/restore, old numbered PDF cleanup, unsaved-drawing output folder prompt, and one-click Python merge fallback (supporting `pypdf` / `PyPDF2` / `PyMuPDF`). 修复大小图框混排页码串行问题；新增纸张选择、参数记忆、`LWDEFAULT` 线宽保护、旧编号 PDF 清理、未保存图纸路径选择与多库兼容的合并脚本。

### v5
- **Added** manually clicked frames are tightened to the real extents of the objects inside (plus a 0.3% margin), fixing excess white space around the exported page. 新增：手动点的图框自动收紧到框内对象的实际外沿（留 0.3% 余量），解决导出页面四周留白过多。

### v4
- **Fixed** the first PDF contained the whole drawing: the plot type was set to *Window* before the window was defined, so it was ignored on the first page. The window is now set first and the plot type is verified; a page that cannot be set up is reported as failed instead of exporting a wrong page. 修复：第一个 PDF 变成全图——之前先切换“窗口”再设窗口坐标，第一页不生效。现在先设窗口再确认；设置不成功的页会报失败，不再导出错误的页。

### v3
- **Fixed** pages were portrait for landscape frames: the paper size is now chosen by its actual dimensions and orientation. 修复：横向图框导出成竖向页面，现在按纸张实际宽高和方向选择。
- **Added** minimum-lineweight prompt (thin layer lineweights are thickened temporarily and restored). 新增：最小线宽提示（过细的图层线宽临时加粗，导出后还原）。
- **Added** warning when `monochrome.ctb` was not applied. 新增：黑白打印样式未生效时提醒。

### v2
- **Added** a relaxed second detection pass, legacy `POLYLINE` frames, and a diagnostic report when no frame is found. 新增：放宽条件的第二轮识别、旧式 `POLYLINE` 图框、找不到图框时输出诊断信息。
- **Changed** faster pairing of lines into rectangles; corrected the manual-mode message. 加快四线矩形配对；修正手动模式的提示文字。

### v1
- Initial version: detect frames (rectangular polylines, four-line rectangles, named blocks), preview in red, export one PDF page per frame as `001.pdf`, `002.pdf`, …, write `merge_pdf.py`; manual two-corner mode. 初版：识别图框、红框预览、逐个导出编号 PDF、生成 `merge_pdf.py`；支持手动点两个对角点。
