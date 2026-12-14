# CAD 插件库 | CAD Plugins

个人 CAD 插件合集，主要为 AutoLISP / Visual LISP 工具，适用于 AutoCAD、中望 CAD（ZWCAD）、浩辰 CAD（GstarCAD）等支持 Visual LISP 的 CAD 软件。

A personal collection of CAD plugins, mainly AutoLISP / Visual LISP tools for AutoCAD, ZWCAD, GstarCAD, and other CAD software with Visual LISP support.

## 插件列表 | Plugins

| 插件 Plugin | 功能 Description | 版本 Version |
| --- | --- | --- |
| [HBDWG 图纸合并](HBDWG/) | 将不同比例的 DWG 文件汇总合并到一个 DWG 文件中，并按每张图自身的折弯注释调整标注字高，图框可按顶边/底边/中线对齐。Merge DWG files of different scales into a single DWG file, adjusting dimension text height based on each drawing's own bend annotation, with frames aligned by top/bottom/center. | v5 |
| [HBPDF 工程图导出 PDF](HBPDF/) | 自动识别 DWG 模型空间里的工程图图框，逐张导出为 PDF（手动点的框会自动收紧到图框边缘），并生成合并 PDF 的 Python 脚本。Automatically detect drawing frames in DWG model space, export each drawing as a PDF (manually clicked frames are tightened to the frame edges), and generate a Python script to merge the PDFs. | v5 |

## 下载 | Download

- **下载全部插件：** 点击本页面右上方的绿色 **Code** 按钮，选择 **Download ZIP**，解压后即可使用。
- **只下载单个插件：** 进入对应插件的文件夹（如 `HBDWG/`），点击 `.lsp` 文件，再点击右上方的下载图标（Download raw file）。

- **Download everything:** Click the green **Code** button at the top right of this page and choose **Download ZIP**, then unzip it.
- **Download a single plugin:** Open the plugin's folder (e.g. `HBDWG/`), click the `.lsp` file, then click the download icon (Download raw file) at the top right.

## 使用方式 | Usage

下载对应插件的 `.lsp` 文件，在 CAD 中使用 `APPLOAD` 命令加载，或直接将文件拖入 CAD 窗口加载。加载后按各插件 README 中的命令运行。

Download the plugin's `.lsp` file and load it in CAD with the `APPLOAD` command, or drag the file into the CAD window. Then run the commands described in each plugin's README.

## 推荐流程 | Recommended Workflow

HBDWG 合并并统一标注 → 保存 DWG → HBPDF 导出各页 → `merge_pdf.py` 合并成一个 PDF

HBDWG merge and unify → save the DWG → HBPDF export pages → `merge_pdf.py` merge into one PDF

## 说明 | Notes

- 插件文件为 UTF-8 编码，中文注释与提示可直接在 GitHub 上阅读。
- Plugin files are encoded in UTF-8 so Chinese comments and prompts render correctly on GitHub.

## 版本说明 | Version Notes

插件版本为开发过程中的内部迭代。早期版本存在一些问题，请勿使用，尤其是 HBDWG v3 的 `HBTY` 命令。当前 HBDWG 与 HBPDF 均为 v5。

Plugin versions are internal iterations from development. Earlier versions had known issues and should not be used, especially the `HBTY` command in HBDWG v3. HBDWG and HBPDF are both currently at v5.

## 许可证 | License

本仓库的插件由 Claude 辅助编写，采用 [MIT 许可证](LICENSE)：任何人都可以自由使用、修改和分发，只需保留版权与许可声明。

The plugins in this repository were written with Claude's assistance and are released under the [MIT License](LICENSE): anyone may freely use, modify, and distribute them, as long as the copyright and license notices are kept.
