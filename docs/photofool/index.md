---
title: PhotoFool
description: Edit pictures in layers, in the browser.
icon: image
---

PhotoFool is the picture editor in the WebStudio suite. A document is a stack of layers. Paint, selections, adjustments, filters, text, masks, and layer styles stay on those layers, so a later change can still be edited. It runs in the browser. Files stay on this device.

![PhotoFool with a dusk poster, histogram, and layers](/photofool/preview.png)

![Ridge at dusk open, with the Curves layer and the histogram](/photofool/editor.png)

![The Layers panel on Ridge at dusk](/photofool/layers.png)

Open [PhotoFool](https://dbrrt.github.io/webstudio/layers/) from the suite, or from the WebStudio menu in the top bar. The tools sit on the left. Layers, History, colour, and the other panels sit on the right. The options bar under the menus shows the settings of the current tool.

## What it does

- **Layers:** pixel, text, fill, adjustment, and group layers, with blend modes, opacity, fill opacity, locks, links, colour labels, and frame times.
- **Masks:** a layer mask hides part of a layer and leaves the pixels. A filter mask limits a kept filter.
- **Layer styles:** Shadow, Glow, Outline, Color overlay, Inner shadow, Inner glow, Bevel, Gradient overlay, and Pattern overlay. Styles follow the layer when it moves.
- **Adjustments:** Levels, Curves, Hue and saturation, and the rest of the list, as layers of their own or written into the pixels.
- **Selections:** Box, Oval, Lasso, Polygon, Magnetic, Quick select, Similar, hue, lightness, subject, and the layer or mask shape. Grow, shrink, feather, smooth, and refine the edge.
- **Paint and retouch:** Paint, Pencil, Erase, Fill, Gradient, Clone, Heal, Lighten, Darken, Blur, Sharpen, Smudge, Replace color, Bring back, Paint pattern, and Erase color.
- **Type:** point text or a wrapping box. Liberation Sans is included. **Add a font** loads a `.ttf` or `.otf` file.
- **Transform:** scale, rotate, distort, bend, content-aware scale, crop, image size, and canvas size.
- **Filters:** blur, noise, stylize, distort, and sharpen, with a live preview. **Keep new filters editable** leaves the filter on the layer.
- **Colour depth:** 8 or 16 bits per channel. PNG, TIFF, and PSD can keep 16 bits on export.
- **Recordings:** record steps, save the recording, and play it on many files from the command line.

PhotoFool opens picture files. Drawing tools such as Pen and Rectangle belong to VectorFool. A WebStudio file from VectorFool can still bring shapes, which PhotoFool can move, style, and turn into pixels.

## Your files

**Open files** lists `.png`, `.jpg`, `.jpeg`, `.webp`, `.avif`, `.gif`, `.tif`, `.tiff`, `.psd`, `.psb`, `.webstudio`, and `.cube`. Drop a file on the page to open it the same way.

**Save document** writes a `.webstudio` file. That file keeps the layers. Open it later in PhotoFool or VectorFool.

**Export** writes PNG, JPEG, WebP, AVIF, GIF, TIFF, or PSD. A picture file turns text, shapes, fills, and layer styles into pixels. PhotoFool says so before the export writes the file.

[File formats](/photofool/files) lists what each kind keeps.

## What you need

- A current or previous major version of Chrome, Edge, Firefox, or Safari.
- WebAssembly, WebGL2, OffscreenCanvas, image decoding, and dialogs.

A document can be up to 16384 pixels on a side, and up to 100 megapixels in total.

## Guides

- [Getting started](/photofool/start): open a picture, add an adjustment, add text, save, and export.
- [File formats](/photofool/files): what PhotoFool opens, saves, and exports.
- [Menus](/photofool/menus): every File, Edit, Image, Layer, Select, Filter, View, Window, and Help command.
- [Workflows](/photofool/workflows): layers, masks, selections, retouch, colour, crop, type, filters, and export.
- [Tools](/photofool/tools): every tool, its key, and what the options bar holds.
- [Paint and retouch](/photofool/paint): brushes, clone, heal, fill, and patterns.
- [Selections](/photofool/select): make, combine, refine, and save a selection.
- [Transform, crop, and size](/photofool/transform): scale, turn, distort, bend, and resize.
- [Layers, masks, and styles](/photofool/layers): stack, hide, style, group, and merge.
- [Adjustments](/photofool/adjust): tone and colour that stay editable.
- [Filters](/photofool/filters): preview a filter, keep it, and mask it.
- [View, panels, and shortcuts](/photofool/view): zoom, guides, panels, appearance, and language.
- [Keyboard shortcuts](/photofool/shortcuts): the default keys, and how to change them.
- [Export](/photofool/export): the whole image, each layer, or a set of slices.
- [Recordings](/photofool/recordings): record steps and play them on many files.
