---
title: File formats
description: What VectorFool opens, saves, and exports.
icon: folder-open
---

**Open files** (`Ctrl+O` or `⌘O`) lists SVG first, then the picture and WebStudio kinds. Drop a file on the page to open it the same way.

![The New document form on Harbor mark](/vectorfool/new.png)

## Documents

| Format | Extension | Open | Save | Export |
| --- | --- | --- | --- | --- |
| SVG | `.svg` | Yes | No | Yes |
| WebStudio | `.webstudio` | Yes | Yes | No |
| PNG | `.png` | Yes | No | Yes |
| JPEG | `.jpg`, `.jpeg` | Yes | No | No |
| WebP | `.webp` | Yes | No | No |
| AVIF | `.avif` | Yes | No | No |
| GIF | `.gif` | Yes | No | No |
| TIFF | `.tif`, `.tiff` | Yes | No | No |
| PSD | `.psd` | Yes | No | No |
| PSB | `.psb` | Yes | No | No |

A picture opens as a pixel layer on the artboard. **Add image as layer** places another picture. A `.webstudio` file keeps shapes, paths, type, and any pixel layers. PhotoFool can open the same file.

VectorFool does not open `.cube` files. Colour lookup tables belong to PhotoFool.

## SVG

SVG export keeps sharp shapes. Layers with pixels or filters become pictures inside the file. Text becomes shapes. Adjustment layers and layer styles are left out. Clipping and masks of shapes and groups are left out. VectorFool says so before the export writes the file. Save the WebStudio file as well to keep everything.

When VectorFool opens SVG, layers with pixels or filters that became pictures inside the file are left out.

## Tabs and recovery

**New document** starts another artboard. Several drawings can stay open as tabs. Drag a tab to change the order. **Close document** asks before unsaved changes are lost.

VectorFool keeps recovery copies in this browser, apart from PhotoFool. After a reload, it can offer to open those copies or delete them.

## Other files

**Open swatches from a file** and **Save the swatches as a file** use `.gpl`. VectorFool uses the fonts already available to the page. Adding a font file belongs to PhotoFool.
