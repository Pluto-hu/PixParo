# FrameScope

A native macOS image comparison workspace with synchronized dataset browsing.

[简体中文](README.zh-CN.md)

FrameScope is based on [RawComp](https://github.com/franklioxygen/raw-comp). Its dataset workflow is informed by [MulimgViewer](https://github.com/nachifur/MulimgViewer), implemented in Swift using the existing native rendering stack.

## Run from source

Requires macOS 14+ and Xcode with Swift 6.1+. Sparkle is the only package dependency; no Python or Node runtime is needed.

```bash
bash scripts/run-debug-app.sh
```

Builds and opens `dist/FrameScope-Debug.app`. Alternatively run `swift run FrameScope`. Automatic updates remain disabled until a FrameScope update feed is configured. Build products and `dist/` are ignored by Git.

## Browse datasets

Use **Datasets** in the toolbar or menu:

- **Single folder:** browse one directory sequentially.
- **Discover source folders:** open a parent directory; its immediate subdirectories become naturally ordered sources.
- **Compare folders:** choose up to six result directories.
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

## Workspaces and comparison

- Save/open `.framescope` workspaces using **⇧⌘S / ⇧⌘O**. Source paths, matching rules, current sample, viewports, adjustments, and layout are retained. Legacy `.rawcomp` and JSON sessions can be opened.
- The last workspace is restored on relaunch. Source images are never modified by browsing.
- Retains RawComp's linked/free pan and zoom, 100% inspection, rotation, synchronized region highlight, histogram, metadata, pixel inspection, and non-destructive comparison adjustments.
- Difference, Delta E, blink, and wipe retain the original two-pane limitation. Current-view exports support PNG/TIFF.

This version supports up to six sources. Multi-ROI magnifiers, multi-sample pages, batch exports, videos, and Python algorithm plugins are future work. New dataset controls are localized in English and Simplified Chinese, with English fallback for other languages.

## Image layout and captions

Four toolbar popovers control **Custom layout**, **Image display scale**, **Image spacing**, and **Captions below images**. Custom grids support 1–6 rows and columns; smaller grids use source pages so every source remains accessible. Display scale (25%–300%) sizes the mosaic proportionally; 100% fits its width, while the existing actual-pixels button inspects source pixels. Both scroll directions remain available for larger mosaics.

Image cells follow the reference image aspect ratio. Full-image mode preserves every pixel; fill mode preserves proportions and crops edges when source ratios differ. Titles are centered in a fixed-height single-line band below each image. Font family, size, color (picker or HEX), and long titles cannot change image geometry. Filenames and metadata no longer overlay images. Layout settings persist in workspaces and local preferences; PNG/TIFF exports include the current source page, spacing, and caption styles.

## Validate

```bash
swift test
python3 scripts/check_l10n.py
```

Tests cover dataset matching, natural ordering, missing sources, recursive paths, ambiguous keys, ordered file lists, legacy sessions, workspace persistence, stale scan cancellation, and the existing image pipeline.
