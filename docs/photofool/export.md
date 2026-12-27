---
title: Export a picture
description: Save the whole image, each layer, or a set of slices.
icon: download
---

**Export** (`Ctrl+E` or `⌘E`) writes a copy for sharing. The layered document stays as it is. The dialog prepares the file first, so it can show the real size before you save.

![The Export image dialog, with format, what to export, and scale](/photofool/export.png)

## What to write

| Choice | What it writes |
| --- | --- |
| The whole image | One file of the flattened picture |
| Each layer as a file | One file per layer |
| Each slice as a file | One file per named slice |
| All layers side by side | One sheet, with a gap between pictures |

PSD always writes the whole document. SVG belongs to VectorFool.

## Formats

| Format | Transparency | 16 bits | Notes |
| --- | --- | --- | --- |
| PNG | Yes | Yes | Default |
| JPEG | No | No | Quality 1 to 100. A fill sits behind transparent areas. |
| WebP | Yes | No | Quality for lossy WebP |
| AVIF | Yes | No | Offered when the browser can write it |
| GIF | Yes | No | Can write animation from layers that have a frame time |
| TIFF | Yes | Yes | |
| PSD | Yes | Yes | Keeps layers |

Scale runs from 1 to 400 percent. Trim removes empty edges. Photo information can go into PNG, JPEG, or WebP of the whole image. Location stays off unless you turn it on.

GIF animation uses **Frame time of layer**. Delay runs from 20 to 655350 milliseconds. Loop and dither sit in the same form.

Settings can be kept as a named preset.

## What a picture file cannot keep

If a format cannot keep every part of the picture, PhotoFool says so before the export writes the file.

- Text, shapes, and fills become pixels.
- Groups with a style become one layer.
- Layer styles become pixels, with shadows, glows, and outlines in a layer of their own.
- Colour lookup tables are left out of PSD layers. Only the flattened image in the file shows them.
- Some adjustments can look a little different in other programs.

A `.webstudio` file keeps the layers. Use that file to open the same document later in PhotoFool or VectorFool.

Record a sequence of steps, save the recording, and play it on many files. [Recordings](/photofool/recordings) covers that path.
