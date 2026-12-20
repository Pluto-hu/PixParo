# SampleStride

**A native macOS workspace for comparing image datasets and inspecting visual differences.**

[简体中文](README.zh-CN.md) · [Downloads](https://github.com/Pluto-hu/SampleStride/releases) · [Issues](https://github.com/Pluto-hu/SampleStride/issues)

SampleStride helps you compare input images, reference images and results from multiple methods in one synchronized view. It is designed for datasets stored locally or on mounted remote filesystems such as NFS.

![SampleStride workspace comparing image datasets](docs/images/samplestride-workspace.png)

## Highlights

- **Dataset browsing** — discover method folders automatically or expand a directory tree in the sidebar and add folders yourself.
- **Synchronized comparison** — browse corresponding samples, link image movement and zoom, inspect metadata and pixels, and use comparison adjustments.
- **Flexible presentation** — arrange images in a custom grid, adjust spacing and captions, reorder or temporarily hide sources, and give sources display aliases.
- **Local magnification** — select one or more regions and compare enlarged crops across linked images.
- **Presets and sessions** — save a workspace with its folders and settings, reopen it from the sidebar, and restore the last workspace on launch.
- **Export** — save the current view as PNG or TIFF, or export the current page or selected images as a transparent SVG with embedded raster images and vector captions.
- **Native macOS experience** — light and dark appearance, English and Simplified Chinese, and a Universal build for Apple silicon and Intel.

## Install

SampleStride requires **macOS 14 or later**. Download the Universal DMG from [GitHub Releases](https://github.com/Pluto-hu/SampleStride/releases), open it, and drag **SampleStride** into **Applications**. The ZIP contains the same app.

The current build uses ad-hoc signing and is not notarized by Apple. macOS may require you to explicitly allow the app on its first launch. Version 0.0.1 cannot check for updates; install 0.0.2 or later manually to enable update checks.

## Quick start

1. Open SampleStride and choose **Open dataset**. Select **Discover source folders** to use the immediate subfolders of a parent directory, or **Browse folders in sidebar** to add directories from a folder tree.
2. Choose a sample in the left sidebar. Corresponding images appear in the comparison area. Use the checkboxes to hide or show sources, drag their handles to reorder them, and edit a source name to set a display alias.
3. Choose the sample set in **Image matching and browsing**. You can use the first visible source, the intersection or the union. Enable **Ignore extension** when matching, for example, PNG results to JPG inputs.
4. Use the magnifier button to select regions for closer comparison. Set the number of rows and columns, spacing, captions and layout zoom with the toolbar controls.
5. Save the current setup in **Workspace presets** in the left sidebar. Click a preset to restore its folders and settings. Its row provides rename, update and delete buttons.

A typical automatic-discovery layout looks like this:

```text
experiment/
  Input/scene01/001.png
  GT/scene01/001.png
  Ours/scene01/001.png
```

Sample keys are based on case-sensitive relative paths. With extension-free matching, ambiguous names within one source are excluded and reported. Missing images are shown as placeholders. Folder browsing and comparison do not modify source images.

## Working with images

- **Navigate:** use the sample list or bottom navigation bar.
- **Zoom:** hold `⌘` and scroll over an image to zoom within its frame. Over canvas whitespace, the same gesture changes the overall layout scale. The bottom-right slider controls layout zoom; the 100% buttons reset their respective image or layout zoom.
- **Magnify:** enable the magnifier and drag a region. Single-region mode replaces the previous selection; multiple-region mode adds color-coded regions. Place crops below images or at a corner, and adjust their styling. Regions are cleared when the sample changes.
- **Select and export:** click an image, use `⌘`-click to toggle individual images, or `⌘`-drag to select several. Export the selected images or the current source page as SVG. Photos remain raster data embedded in the SVG.
- **Customize:** the sidebar sections can be expanded, collapsed and resized. Caption font, size, color, spacing and grid dimensions are adjustable. Custom grids use source pages when needed.

Workspace presets are stored in the local app preferences and include source paths, order, visibility, aliases, sample position, layout and adjustment settings. They do not copy image files. `.samplestride` session files can also be saved and opened with `⇧⌘S` and `⇧⌘O`.

## Remote datasets and caching

SampleStride indexes filenames separately from loading image pixels. Sources are indexed incrementally, and images on the current source page appear individually as they finish loading. The app caches decoded images in memory and preloads neighboring samples when space permits; it does not download the entire dataset. First-time folder scans and uncached images may still take time over NFS.

Use the sidebar refresh button after files change on the server. It rebuilds the directory index and clears the image cache. If a remote directory is unavailable, its saved path remains in the workspace so it can be reconnected.

## Build from source

Install Xcode with Swift 6.1 or later, then run:

```bash
git clone https://github.com/Pluto-hu/SampleStride.git
cd SampleStride
bash scripts/run-debug-app.sh
```

The script builds and opens `dist/SampleStride-Debug.app`. To run the checks and create a Universal release build:

```bash
bash scripts/verify_comparison_adjustments.sh
python3 -m unittest discover -s scripts/tests -v
bash scripts/build-release.sh
```

The release build produces `dist/SampleStride.app`, a DMG, a ZIP and `SHA256SUMS.txt`. Xcode 26 is required to compile the Icon Composer asset. `.github/workflows/release.yml` can run a test build from **Actions → Release** or publish when a matching version tag is pushed.

## Feedback and contributions

Found a problem or have a suggestion? Please [open an issue](https://github.com/Pluto-hu/SampleStride/issues). Pull requests are welcome; please describe the changes and how you tested them.

## Acknowledgements

SampleStride is based on [RawComp](https://github.com/franklioxygen/raw-comp). Its dataset workflow draws inspiration from [MulimgViewer](https://github.com/nachifur/MulimgViewer). The application is implemented in Swift using macOS-native image frameworks.

## Star History

[![Star History Chart](https://api.star-history.com/svg?repos=Pluto-hu%2FSampleStride&type=Date)](https://www.star-history.com/#Pluto-hu/SampleStride&Date)
