# SampleStride

A native macOS image comparison workspace with synchronized dataset browsing.

[简体中文](README.zh-CN.md)

SampleStride is based on [RawComp](https://github.com/franklioxygen/raw-comp). Its dataset workflow is informed by [MulimgViewer](https://github.com/nachifur/MulimgViewer), implemented in Swift using the existing native rendering stack.

## Run from source

Requires macOS 14+ and Xcode with Swift 6.1+. Sparkle is the only package dependency; no Python or Node runtime is needed.

```bash
bash scripts/run-debug-app.sh
```

Builds and opens `dist/SampleStride-Debug.app`. Alternatively run `swift run SampleStride`. Automatic updates remain disabled until a SampleStride update feed is configured. Build products and `dist/` are ignored by Git.

## Interface language

Use **中 / EN** at the right of the toolbar, or **Language / 语言** in the menu bar, to select **简体中文**, **English**, or the system language. Changes apply immediately and persist across launches; loaded datasets, images, and layout stay intact. The gear settings also include the language picker.

## Browse datasets

Use **Datasets** in the toolbar or menu:

- **Single folder:** browse one directory sequentially.
- **Discover source folders:** open a parent directory; its immediate subdirectories become naturally ordered sources.
- **Browse folders in sidebar:** open the embedded folder tree and add/remove any folders as comparison items.
- **Compare folders:** choose result directories without a fixed count limit.
- **Open image list:** load an ordered UTF-8 TXT or one-column CSV. Relative paths resolve against the list file. CSV may have a `path`, `file`, or `filename` header; quote paths containing commas.

```text
experiment/
  Input/scene01/001.png
  GT/scene01/001.png
  Ours/scene01/001.png
```

Images match by case-sensitive relative path. Recursive scanning is enabled by default. Choose the first source as the sample reference, the intersection of all sources, or their union. Missing results remain visible as placeholders. Optional extension-free matching excludes ambiguous keys and reports them instead of choosing a file arbitrarily.

The sidebar supports source ordering/removal, adding folders, relocating disconnected directories, filtering samples, and rescanning. **Browse sources sequentially** visits one source after another. **Keep zoom and position** preserves viewports across samples.

The bottom bar provides previous/next, sample number, a position slider, and automatic playback. Playback follows the most recent navigation direction and stops at the end. Use **⌘[ / ⌘]** to navigate and **Esc** to pause. The interval is in seconds (0.1–60). **⌥⌘O** opens automatic source discovery.

### Embedded manual folder browser

Automatic discovery uses the original behavior: the chosen parent's immediate subfolders become sources, with no dataset/variant classification dialog.

For irregular layouts, click the folder-tree button beside the sidebar heading, or choose **Browse folders in sidebar**. The browser stays inside the main sidebar. Type a root path and press Return (for example `/Volumes/LLIE-Result`), or use the folder button to choose one. Expand folders level by level and use **+** beside any image directory to add it to **Current comparison**. Use **−** beside a directory or comparison item to remove it. Multiple versions of the same method can be compared together.

Only the expanded level is listed, asynchronously; image indexing starts when a folder is added. There are no assumptions about dataset names, methods, weights or directory depth. Names display relative paths beneath the chosen root, so same-named leaf folders can be distinguished. Changing the browsing root keeps the current comparison items. Removing the final item retains the tree so you can continue selecting folders.

New empty manual comparisons default to all sample names and extension-free matching, supporting PNG results alongside JPG/BMP originals; existing comparison settings are retained when adding items. Expand **Image matching and browsing** to change matching, recursion or extension handling. Adding, removing or reordering manual items retains decoded image caches; explicit **Rescan** invalidates them. Workspaces with comparison items save the root and selected folders. All source browsing is read-only.

In both automatic and manual comparisons, the checkbox before each item temporarily hides or shows it; the separate **−** button removes it. There is no fixed limit on visible sources; hidden items stay in the list. Edit the name field to set a display alias for the image caption and SVG export (clear it to restore the directory name). This changes no files or folder names. Visibility and aliases are saved with the workspace. Renaming only updates captions; hiding preserves the decoded image cache.

### Reordering, sidebar sizes and workspace presets

Drag the handle before a source name onto the upper or lower half of another row to insert it before or after that source. Image order follows immediately; aliases, hidden items and the current sample stay attached to their sources. Drag the horizontal dividers between the folder tree, sources, matching options and sample list to change their heights. Pointer movement is measured in stationary sidebar coordinates; live sizes stay in memory during the drag and are saved when released, avoiding feedback and repeated preference writes.

Matching mode, recursive scanning, extension matching, sequential browsing, viewport preservation and playback interval become defaults for new comparisons. Closing a dataset retains these preferences.

Use the **Workspace presets** stack icon in the sidebar header to name and save the current workspace. Click a preset to reopen it; the **…** button on the same row provides Rename, Update from current workspace and Delete. Rename edits the name inline (Return/✓ saves; Esc/× cancels) without changing saved folders or settings. Presets include paths and order, aliases and visibility, matching options, sample position, viewports, grid/captions, magnifier settings and image adjustments. They save configuration only, without copying images. Saved presets are also available from the Dataset menu. The inspector’s Save Preset control uses the same workspace preset list and includes the open dataset folders. Presets can be saved while indexing is still in progress. Earlier adjustment-only presets remain in an explicitly labeled submenu; re-save once to include dataset paths.

Normal window close or app quit flushes the latest workspace immediately. Relaunch restores that state before considering the optional recent-session-file fallback, including layout scale and image viewports. If a remote mount is offline, selected paths and the last sample key remain available; reconnect and rescan to continue. Magnifier selection rectangles still clear when images change.

## NFS and remote folders

Filename indexing and decoded-image caching are separate. A session-local index is reused when reordering, hiding/showing, removing sources or changing reference/intersection/union, extension matching or sequential browsing. Adding a source indexes only the new folder; relocating a source or changing recursion builds the required new index. Explicit refresh invalidates directory indices and decoded images. Server-side filename changes therefore need a refresh.

New indices are published source by source: the reference folder is indexed first, then sources on the current page, then the remaining folders. Available samples and their images can appear before all folders finish. The sample list remains provisional during indexing (in particular for intersection matching). First-time enumeration of an individual folder still takes time; the app never downloads the whole image dataset.

Only images for the current source page are loaded. Each completed image is displayed immediately, while slow or failed images retain individual placeholders. Fresh cached pixels are installed synchronously when changing samples, so an already-prefetched group does not flash loading placeholders. Switching samples clears old pixels immediately so samples cannot be mixed. Switching pages cancels unneeded reads; off-page pixels are released from panes and retained only within the bounded image cache. Additional index results do not restart images already being read. Export waits for the current page's pending items, rather than every source page.

A shared LRU stores decoded images and metadata in memory, with a budget of 1/32 of physical RAM capped at 256 MiB and 128 entries. Live panes and rendering buffers are additional memory. Once the current page is ready, prefetching can proceed even while unrelated folders are still indexing. It prioritizes the next two samples in the browsing direction, then one behind, within the same source page; sequential mode also prefetches across source boundaries. At most three file loads run concurrently, with one speculative load. No disk image cache or full-dataset download is created.

Fresh image hits avoid filesystem access for 30 seconds; later access checks file size and modification time. After changing files on the server, use the sidebar refresh button to rebuild indices and reload images. Console diagnostics under subsystem `com.samplestride.app`, categories `dataset-index` and `dataset-loading`, record source indexing and per-image loading times. All source access remains read-only.

## Workspaces and comparison

- Save/open `.samplestride` workspaces using **⇧⌘S / ⇧⌘O**. Source paths, matching rules, current sample, viewports, adjustments, and layout are retained.
- The last workspace is restored on relaunch. Source images are never modified by browsing.
- Retains RawComp's linked/free pan and zoom, 100% inspection, rotation, synchronized region highlight, histogram, metadata, pixel inspection, and non-destructive comparison adjustments.
- Difference, Delta E, blink, and wipe retain the original two-pane limitation. Current-view exports support PNG/TIFF.

Dataset comparisons have no fixed source-count limit. The default grid grows vertically; custom grids use source pages. Multi-sample pages, batch exports, videos, and Python algorithm plugins are future work. New dataset controls are localized in English and Simplified Chinese, with English fallback for other languages.

## Image layout and captions

Toolbar popovers control **Custom layout**, **Image spacing**, and **Captions below images**. An Office-style zoom bar at the bottom right provides minus, a slider, plus, the current percentage, and a **100%** reset button for the overall grid. Custom grids support 1–6 rows and columns; smaller grids use source pages so every source remains accessible. Display scale (25%–300%) sizes the mosaic proportionally; 100% fits its width, while the existing actual-pixels button inspects source pixels. Both scroll directions remain available for larger mosaics.

Image cells follow the reference image aspect ratio. Full-image mode preserves every pixel; fill mode preserves proportions and crops edges when source ratios differ. Titles are centered in a fixed-height single-line band below each image. Font family, size, color (picker or HEX), and long titles cannot change image geometry. Filenames and metadata no longer overlay images. Layout settings persist in workspaces and local preferences; PNG/TIFF exports include the current source page, spacing, and caption styles.

Command-scroll over image pixels zooms within the existing pane (respecting linked viewports). Over letterbox space, captions, gaps, or unused cells it scales the grid, capped at about 1% per event with finer trackpad increments. Ordinary scrolling remains unchanged. Relaunch and saved workspaces restore their stored image viewports. Layout zoom controls use 1% increments and keep manually zoomed content proportional to its frame. The 100% button resets only the grid scale, preserving relative image zoom. A native scroll container handles blank-space events directly, including events forwarded from image letterboxing. Native pinch recognition also supports trackpads and mouse tools such as Mac Mouse Fix that translate Command-wheel into magnification gestures, without requiring those tools for ordinary mouse scrolling.

## Selection, themes and SVG export

Image-wheel and pinch zoom stop at whole-image fit (100% of the pane). **Image 100%** resets image viewports; the bottom-right **100%** resets only the layout scale. Images have no border unless selected. Click a picture to select it, click canvas whitespace to clear selection, Command-drag to marquee-select, or Command-click to toggle individual pictures.

The half-filled circle menu switches between light, dark and system appearance and remembers the choice. Default caption colors adapt; custom text colors stay as chosen.

The export menu supports the current source page or selected pictures as SVG. Images are embedded PNG data and captions are vector text. Viewports, rotation, grid positions, gaps and caption styling are retained. All SVG exports trim unused outer grid rows and columns while preserving holes and relative cell positions. Backgrounds are always transparent, independent of the application theme; captions use the configured color (black by default), and rotated PNGs retain their alpha. Selection decorations are omitted. Photos remain raster images inside the standalone SVG.

## Local magnifier

Choose **Single region** or **Multiple regions** in the magnifier settings, then enable the toolbar magnifying glass and drag on an image. Single mode replaces the previous selection. Multiple mode appends regions with stable numbered, automatically colored source/preview pairs. Switching back to single mode retains the selected region, or the most recent if none is selected. Linked panes share region IDs, positions, colors, edits and deletion; unlink to edit a pane independently.

Click a source box or preview to select it. While selection mode is enabled, drag a box to move it, drag a corner to resize, or drag a corner preview to reposition it. In single mode, dragging over a preview starts a replacement selection; hold Option while dragging to move that preview. **Delete** and the toolbar trash button remove the selected region; the adjacent eraser clears all regions. Clicking blank canvas deselects. **Esc** cancels an in-progress selection, otherwise exits selection mode while retaining previews. Command-drag remains multi-image selection; Command-wheel and native pinch retain their image/layout zoom behavior.

The settings panel edits the selected region's factor, colors, border and factor label; deselect or choose **Defaults for new regions** to edit defaults. Multiple regions start with different automatic colors. Placement is shared across regions. Corner previews touch the visible image edges and pack without overlap, scaling down together only when their requested sizes cannot fit. Every preview preserves the entire selected crop. Below-image previews stack in number order, each matching the visible main-image width and crop aspect ratio, with automatic magnification.

Mode, placement and defaults persist; workspace restoration also restores the saved tool mode. All regions clear when changing images, including returning to a previous sample. Crops use decoded images in memory and never rewrite or reread source files. PNG/TIFF and transparent SVG exports share the live layout, colors, numbering, preview positions and styling. Photos remain embedded raster images in SVG.

## Automated builds and releases

The current version is **0.1.0**, build **1**. `.github/workflows/ci.yml` builds, tests and checks translations on Apple Silicon and Intel macOS runners for pushes to `main` and pull requests. The workflows select Xcode 26.2 explicitly.

`.github/workflows/release.yml` builds a Universal app for macOS 14+, packages an ad-hoc-signed DMG and ZIP, and generates `SHA256SUMS.txt`. No extra repository secrets or Apple certificates are required. These builds are not notarized; macOS may require explicit approval on first launch. In-app Sparkle updates are not configured yet.

First push the committed workflow files to `main`. To test packaging, open **Actions → Release → Run workflow**, leave the tag empty and **publish unchecked**. Download the installation files from that run's Artifacts; they are retained for 14 days. Manual runs publish only when **publish** is explicitly checked and an existing version tag is selected or supplied.

After testing, publish the current version by tagging the same committed code:

```bash
git push origin main
git tag -a v0.1.0 -m "SampleStride 0.1.0"
git push origin v0.1.0
```

The tag triggers verification, builds both architectures, verifies the archives, then uploads all assets to a draft GitHub Release before publishing it. An already-published version is never overwritten; use a new version tag for subsequent releases. Keep `AppVersion.swift` and `Info.plist` version/build values in sync and increment the build number. Tags must match exactly (`v<version>`). The optional `scripts/release.sh` bump helper updates both files and requires an authenticated GitHub CLI for workflow monitoring.

Local packaging uses the same script as Actions:

```bash
python3 scripts/check-release-version.py --tag v0.1.0
bash scripts/build-release.sh
cd dist
shasum -a 256 -c SHA256SUMS.txt
```

Outputs: `dist/SampleStride.app`, `SampleStride-0.1.0-macOS-universal.dmg`, `SampleStride-0.1.0-macOS-universal.zip`, and `SHA256SUMS.txt`.

## Validate

```bash
swift test
python3 scripts/check_l10n.py
```

Tests cover dataset matching, natural ordering, missing sources, recursive paths, ambiguous keys, ordered file lists, workspace persistence, stale scan cancellation, and the existing image pipeline.
