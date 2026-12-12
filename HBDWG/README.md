# HBDWG 图纸合并 | HBDWG DWG Merge

## 功能 | Description

**中文：** CAD 插件，可选择比例不同的 DWG 文件，汇总合并到一个 DWG 文件当中。合并时每张图的标注字高会跟着它自己的折弯注释走，避免不同比例图纸合并后标注大小不一致。

**English:** A CAD plugin that merges DWG files of different scales into a single DWG file. During the merge, each drawing's dimension text height follows its own bend annotation, so dimensions stay consistent even when drawings use different scales.

## 适用软件 | Compatibility

AutoCAD / 中望 CAD（ZWCAD）/ 浩辰 CAD（GstarCAD），需支持 Visual LISP。

AutoCAD / ZWCAD / GstarCAD with Visual LISP support.

## 命令 | Commands

| 命令 Command | 作用 Description |
| --- | --- |
| `HBDWG` | 合并文件夹里的 DWG，每张图的标注字高跟着它自己的折弯注释。Merge the DWG files in a folder, with each drawing's dimension text height following its own bend annotation. |
| `HBPP` | 手动匹配：点一个参照文字，再框选标注。Manual matching: pick a reference text, then select dimensions by window. |

## 文件 | Files

- `HBDWG_v4.lsp` — 插件本体 v4 | Plugin file, v4

## 操作方式 | How to Use

详细操作步骤待补充。

Detailed operating instructions to be added.
