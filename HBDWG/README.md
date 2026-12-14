# HBDWG 图纸合并 | HBDWG Merge DWGs and Unify Dimensions

## 作用 | Purpose

把一个文件夹里的所有 DWG 合并到当前图纸，按行排列，每张图上方标注文件名。不同高度的图框可按顶边、底边或中线对齐到同一条水平线，文件名在每行的同一高度。
Merges all DWGs in a folder into the current drawing, arranged in rows, with the file name above each one. Frames of different heights can be aligned by their top edges, bottom edges, or center lines on one horizontal line, with file names at one height above each row.

每张图的标注统一成同一种样式（同一图层、颜色、字体、箭头），字高跟随该图自己的折弯注释，所以和各自图框比例相符。
Dimensions get one common style (same layer, color, font, arrows). Text height follows each drawing's own bend notes, so it fits that drawing's frame scale.

尺寸数值、公差、前后缀、手改的标注文字都保留。源文件不会被修改。
Dimension values, tolerances, prefixes/suffixes and manually edited dimension text are preserved. Source files are never modified.

不同文件里同名的图块、文字样式、标注样式会自动改名，避免互相覆盖。
Same-named blocks, text styles and dimension styles from different files are renamed automatically so they don't overwrite each other.

## 适用软件 | Compatibility

AutoCAD / 中望 CAD（ZWCAD）/ 浩辰 CAD（GstarCAD），需支持 Visual LISP。

AutoCAD / ZWCAD / GstarCAD with Visual LISP support.

## 命令 | Commands

| 命令 Command | 用途 Use |
| --- | --- |
| `HBDWG` | 合并并统一标注 / Merge and unify |
| `HBPP` | 在已有图上手动匹配 / Manual match on an existing drawing |

## 用法 | Steps (HBDWG)

1. 新建一张空白公制图纸，图里有内容时脚本会拒绝运行。
   Create a blank metric drawing. The command refuses to run if the drawing already has content.
2. `APPLOAD` 加载 `HBDWG_v5.lsp`，输入 `HBDWG`。
   Load `HBDWG_v5.lsp` with `APPLOAD`, then type `HBDWG`.
3. 选中文件夹里任意一个 DWG，脚本会处理该文件夹里的全部 DWG。
   Pick any one DWG in the folder; all DWGs in that folder are processed.
4. 输入“标注字高 = 折弯注释字高 × 倍数”，回车为 1.0。
   Enter the multiplier for "dimension text height = bend-note height × factor"; Enter = 1.0.
5. 输入每行放几张图，回车为 5。
   Enter how many drawings per row; Enter = 5.
6. 选择图框对齐方式：`Top` 顶边对齐（回车默认）、`Bottom` 底边对齐、`Center` 中线对齐。没识别到图框的文件按整体外框对齐。
   Choose frame alignment: `Top` (Enter, default), `Bottom`, or `Center`. Files whose frame is not found are aligned by their overall extents.
7. 看命令行结尾列出的“请检查”文件，例如没找到折弯注释、没识别到图框的图。
   Check the files listed at the end under "请检查" (to check), e.g. drawings with no bend notes or no frame found.

## 用法 | Steps (HBPP)

某张图的标注大小不对时：先点一条这张图的折弯注释，再框选这张图里的标注。
If one drawing's dimension size is off: click one bend note of that drawing, then window-select its dimensions.

## 注意 | Notes

- 只合并模型空间，布局里的内容不会带过来。
  Model space only; layout (paper space) content is not brought in.
- 折弯注释按“带角度，并且带上、下、折、UP 或 DOWN 的短文字”识别。
  Bend notes are recognized as short text containing an angle plus 上/下/折/UP/DOWN.
- 一次 `U` 可以撤销整个合并。
  One `U` undoes the whole merge.
- 不要使用旧版本，尤其是 v3 的 `HBTY`。
  Do not use older versions, especially `HBTY` from v3.

## 文件 | Files

- `HBDWG_v5.lsp` — 插件本体 v5 | Plugin file, v5
