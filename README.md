# CAD 插件库 | CAD Plugins

个人 CAD 插件合集，主要为 AutoLISP / Visual LISP 工具，适用于 AutoCAD、中望 CAD（ZWCAD）、浩辰 CAD（GstarCAD）等支持 Visual LISP 的 CAD 软件。

A personal collection of CAD plugins, mainly AutoLISP / Visual LISP tools for AutoCAD, ZWCAD, GstarCAD, and other CAD software with Visual LISP support.

## 插件列表 | Plugins

| 插件 Plugin | 功能 Description | 版本 Version |
| --- | --- | --- |
| [HBDWG 图纸合并](HBDWG/) | 将不同比例的 DWG 文件汇总合并到一个 DWG 文件中，并按每张图自身的折弯注释调整标注字高。Merge DWG files of different scales into a single DWG file, adjusting dimension text height based on each drawing's own bend annotation. | v4 |
| [HBPDF 工程图导出 PDF](HBPDF/) | 自动识别 DWG 模型空间里的工程图图框，逐张导出为 PDF，并生成合并 PDF 的 Python 脚本。Automatically detect drawing frames in DWG model space, export each drawing as a PDF, and generate a Python script to merge the PDFs. | v2 |

## 使用方式 | Usage

下载对应插件的 `.lsp` 文件，在 CAD 中使用 `APPLOAD` 命令加载，或直接将文件拖入 CAD 窗口加载。加载后按各插件 README 中的命令运行。

Download the plugin's `.lsp` file and load it in CAD with the `APPLOAD` command, or drag the file into the CAD window. Then run the commands described in each plugin's README.

## 推荐流程 | Recommended Workflow

HBDWG 合并并统一标注 → 保存 DWG → HBPDF 导出各页 → `merge_pdf.py` 合并成一个 PDF

HBDWG merge and unify → save the DWG → HBPDF export pages → `merge_pdf.py` merge into one PDF

## 说明 | Notes

- 插件文件为 UTF-8 编码，中文注释与提示可直接在 GitHub 上阅读。
- Plugin files are encoded in UTF-8 so Chinese comments and prompts render correctly on GitHub.
