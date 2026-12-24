<p align="center">
  <img src="website/assets/app-icon.png" alt="PixParo logo" width="160" height="160">
</p>

<h1 align="center">PixParo</h1>

<p align="center"><strong>一款用于数据集浏览与图像效果对比的原生 macOS 工作台。</strong></p>

<p align="center">
  <a href="README.md"><img src="https://img.shields.io/badge/Language-English-blue?style=flat-square" alt="English"></a>
  <a href="https://pluto-hu.github.io/PixParo/"><img src="https://img.shields.io/badge/PixParo-%E5%AE%98%E7%BD%91-2ea44f?style=flat-square" alt="官网"></a>
  <a href="https://github.com/Pluto-hu/PixParo/releases"><img src="https://img.shields.io/badge/GitHub-%E4%B8%8B%E8%BD%BD%E5%AE%89%E8%A3%85-e67e22?style=flat-square&amp;logo=github&amp;logoColor=white" alt="下载安装"></a>
  <a href="https://github.com/Pluto-hu/PixParo/issues"><img src="https://img.shields.io/badge/GitHub-%E9%97%AE%E9%A2%98%E5%8F%8D%E9%A6%88-blue?style=flat-square&amp;logo=github&amp;logoColor=white" alt="问题反馈"></a>
  <a href="https://blog.quantumlsolation.dpdns.org/"><img src="https://img.shields.io/badge/%E4%BD%9C%E8%80%85-%E5%8D%9A%E5%AE%A2-8250df?style=flat-square" alt="作者博客"></a>
</p>

PixParo 将输入图、参考图和多个方法的结果放在同一个视图中，方便同步浏览、局部放大和导出对比图。支持本地目录，也支持通过 NFS 等方式挂载的远程目录。

![PixParo 图像数据集对比工作区](docs/images/pixparo-workspace.png)

## 功能特点

- **数据集浏览**：自动发现父目录下的方法目录，或在左侧目录树逐级展开并手动添加对比目录。
- **同步对比**：浏览对应样本，联动移动和缩放，查看元数据、像素信息并调整对比效果。
- **自由排版**：自定义网格、间距和图片下方标题，拖动调整来源顺序，临时隐藏来源并设置显示别名。
- **局部放大**：框选一处或多处区域，在联动图片之间对比放大细节。
- **预设与工作区**：将目录和配置保存为预设，在左侧栏快速打开，启动时恢复上次工作区。
- **导出**：将当前视图导出为 PNG，或将当前页／选中图片导出为透明背景 SVG。SVG 内嵌栅格图片和矢量文字。
- **原生 macOS 体验**：支持深浅色、中英文，以及 Apple Silicon 和 Intel 通用构建。

## 安装

需要 **macOS 14 或更高版本**。从 [GitHub Releases](https://github.com/Pluto-hu/PixParo/releases) 下载 Universal DMG，打开后将 **PixParo** 拖入 **应用程序**。ZIP 中包含相同的应用。

当前构建使用 ad-hoc 签名，尚未经过 Apple 公证。首次打开时，macOS 可能需要你手动允许运行。软件支持自动检查更新。

## 快速上手

1. 打开 PixParo，点击 **打开数据集**。选择 **自动发现来源目录**，把父目录的直接子目录加入对比；或选择 **目录浏览**，在左侧树中手动添加任意目录。
2. 在左侧选择样本。对应图像会出现在对比区。使用复选框显示或隐藏来源，拖动来源前的手柄调整顺序，编辑来源名称可设置显示别名。
3. 在 **图片匹配与浏览设置** 中选择样本集合，可使用第一个可见来源、所有来源的交集或并集。PNG 结果和 JPG 原图等扩展名不一致时，可开启 **忽略扩展名匹配**。
4. 点击放大镜并在图片上框选区域。通过工具栏调整行列、间距、标题和整体缩放。
5. 在左侧 **工作区预设** 中保存当前配置。点击预设名称即可恢复目录和设置；预设行右侧提供重命名、更新和删除按钮。

自动扫描适用于下面这样的目录结构：

```text
experiment/
  Input/scene01/001.png
  GT/scene01/001.png
  Ours/scene01/001.png
```

样本按区分大小写的相对路径匹配。忽略扩展名时，如果同一来源中有多个文件对应同一个样本键，该键会被排除并提示。缺失图片显示为占位。浏览和对比过程不会修改源图片。

## 图像操作

- **切换样本**：使用左侧列表或底部导航栏。
- **缩放**：按住 `⌘` 在图像上滚动可缩放图像，在画布空白处滚动可调整整体排版比例。右下角滑块控制整体缩放，相应的 100% 按钮可重置图像或排版缩放。
- **局部放大**：开启放大镜后框选区域。单选框模式会替换已有选区，多选框模式会添加不同颜色的选区。放大图可放在原图下方或角落，并可调整样式。切换样本时选区会清除。
- **选择与导出**：点击图片选中，`⌘` 点击可切换单张图片的选中状态，`⌘` 拖动可框选多张。可将选中图片或当前来源页导出为 SVG，图片以栅格数据嵌入其中。
- **调整界面**：左侧各区可以展开、折叠和调整高度。支持调节标题字体、字号、颜色、图片间距与网格行列；自定义网格容量不足时可切换来源页。

工作区预设保存在本机应用偏好中，包含来源路径、顺序、显隐、别名、样本位置、排版和调整参数，不复制图片。也可以使用 `⇧⌘S` 和 `⇧⌘O` 保存、打开 `.pixparo` 工作区文件。

## 远程数据集与缓存

PixParo 分开处理文件名索引和图片加载。来源目录逐步建立索引，当前来源页的图片加载完成后逐张显示。软件在内存中缓存解码图片，并在空间允许时预读相邻样本，不会下载整个数据集。首次扫描目录和读取未缓存的远程图片仍可能需要等待。

服务器上的文件有变化时，点击侧栏刷新按钮重建索引并清空图片缓存。远程目录暂时不可用时，工作区仍保留路径，重新连接后可继续使用。

## 从源码运行

安装带有 Swift 6.1 或更高版本的 Xcode，然后运行：

```bash
git clone https://github.com/Pluto-hu/PixParo.git
cd PixParo
bash scripts/run-debug-app.sh
```

脚本会构建并打开 `dist/PixParo-Debug.app`。运行检查并构建 Universal 发布包：

```bash
bash scripts/verify_comparison_adjustments.sh
python3 -m unittest discover -s scripts/tests -v
bash scripts/build-release.sh
```

发布构建会在 `dist/` 下生成应用、DMG、ZIP 和 `SHA256SUMS.txt`。编译 Icon Composer 图标需要 Xcode 26。`.github/workflows/release.yml` 支持在 **Actions → Release** 中测试打包，推送匹配版本的标签后可自动发布。

## 反馈与贡献

遇到问题或有功能建议，欢迎[提交 Issue](https://github.com/Pluto-hu/PixParo/issues)。也欢迎提交 Pull Request，请说明修改内容及测试方式。

## 开源许可证

PixParo 采用 [MIT 许可证](LICENSE)。项目包含来自 [RawComp](https://github.com/franklioxygen/raw-comp) 的代码，其版权归 Peifan Li 所有（© 2026），同样采用 MIT 许可证。

## 致谢

PixParo 基于 [RawComp](https://github.com/franklioxygen/raw-comp) 开发，数据集工作流参考了 [MulimgViewer](https://github.com/nachifur/MulimgViewer)。项目使用 Swift 和 macOS 原生图像框架实现。

## Star 趋势

[![Star History Chart](https://api.star-history.com/svg?repos=Pluto-hu%2FPixParo&type=Date)](https://www.star-history.com/#Pluto-hu/PixParo&Date)
