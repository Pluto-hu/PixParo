# FrameScope

原生 macOS 图像对比工作台，支持数据集目录同步浏览。

基于 [RawComp](https://github.com/franklioxygen/raw-comp) 开发，数据集工作流参考 [MulimgViewer](https://github.com/nachifur/MulimgViewer)，使用 Swift 和 macOS 原生图像框架实现。

## 从源码运行

需要 macOS 14+、Swift 6.1+ 和对应 Xcode 工具链，不需要安装 Python、Node 或 Qt。

```bash
bash scripts/run-debug-app.sh
```

脚本构建并打开 `dist/FrameScope-Debug.app`。也可使用 `swift run FrameScope`。尚未配置 FrameScope 更新源，自动更新暂不启用。

## 打开数据集

工具栏或菜单中的“数据集”提供四种入口：

- **单目录浏览**：逐张查看一个目录中的图片。
- **自动发现来源目录**：选择父目录，每个直接子目录代表一个方法，按自然顺序排列。
- **手动选择对比目录**：选择最多六个模型结果目录，可在侧栏调整顺序。
- **打开图片清单**：支持 UTF-8 TXT（每行一个路径）和单列 CSV。相对路径以清单所在位置为基准，CSV 可有 `path`、`file`、`filename` 表头，包含逗号的路径使用双引号。

例如：

```text
experiment/
  Input/scene01/001.png
  GT/scene01/001.png
  Ours/scene01/001.png
```

默认递归扫描，通过区分大小写的相对路径匹配样本，因此不同场景的同名图片不会混淆。样本集合可以选择“第一个来源为基准”“所有来源的交集”或“所有来源的并集”。缺图会显示占位提示，不会将不同样本错配。

可开启“忽略扩展名匹配”，例如对应 PNG 与 JPG；同一来源有多个文件映射到同一个键时，该键会被排除并给出提示。

侧栏支持样本搜索、来源上移下移、添加移除、离线目录重新定位，以及重新扫描。“按来源依次浏览”会先看完一个来源再进入下一个；“翻页时保留缩放与位置”适合连续检查同一区域。

## 导航与保存

- 底栏：上一张、下一张、编号跳转、位置滑块、自动播放和秒数间隔（0.1–60 秒）。
- **⌘[ / ⌘]**：上一个／下一个样本；**Esc**：暂停播放。播放沿最近一次翻页方向进行，到边界停止。
- **⌥⌘O**：自动发现来源目录。
- **⇧⌘S / ⇧⌘O**：保存／打开 `.framescope` 工作区，保留目录、匹配规则、浏览位置、视口、调整和布局。仍可打开旧 `.rawcomp` 和 JSON 会话。
- 重启恢复上次工作区；目录断线时可重新定位。浏览操作不修改原始图片。

保留上游的多图联动缩放与平移、100% 查看、旋转、区域标记、直方图、元数据、像素读取和非破坏性图像调整。差异图、Delta E、闪烁与滑动对比仍限双图模式，当前视口可导出 PNG/TIFF。

当前最多六个来源；多 ROI 放大镜、多样本同页、批量导出、视频和 Python 算法插件尚未实现。新增数据集界面提供中英双语，其他语言回退为英语。

## 验证

```bash
swift test
python3 scripts/check_l10n.py
```

项目源代码仓库：[Pluto-hu/FrameScope](https://github.com/Pluto-hu/FrameScope)。`.build`、`dist` 和本机文件已通过 `.gitignore` 排除。
