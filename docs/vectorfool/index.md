---
title: VectorFool
description: Draw shapes and paths in the browser.
icon: pen-tool
---

VectorFool is the drawing app in the WebStudio suite. Shapes, paths, and text stay editable. A new page opens on a 1600 × 1200 artboard. Files stay on this device.

![VectorFool with a harbor mark and a selected path](/vectorfool/preview.png)

![Harbor mark with Direct Selection on the shore path](/vectorfool/editor.png)

![The Pen tool on Harbor mark](/vectorfool/pen.png)

Open [VectorFool](https://dbrrt.github.io/webstudio/paths/) from the suite, or from the WebStudio menu in the top bar. The tools sit on the left. Layers sit on the right. VectorFool starts on **Selection**.

## What it does

- **Selection and Direct Selection:** move a whole object, or one anchor or handle.
- **Pen:** click for a corner, drag for a curve. Click the first point to close. Enter leaves the path open. Shift+Enter closes it.
- **Shapes:** Rectangle, Ellipse, Polygon, Star, and Line. Shift keeps equal sides, or a line in steps of 45 degrees.
- **Combine:** Join, Cut out, Overlap only, and Without the overlap.
- **Type:** point text or a wrapping box. Type can follow a path. Letters can become shapes.
- **Paint:** fill, outline, gradient, line width, dashes, and layer styles.
- **Files:** open SVG or a WebStudio file, save a WebStudio file, export SVG or PNG.

Paint, crop, filters, the brush panel, and the histogram belong to PhotoFool. A WebStudio file can still move from one product to the other.

## Your files

**Open files** lists `.svg` first, then `.png`, `.jpg`, `.jpeg`, `.webp`, `.avif`, `.gif`, `.tif`, `.tiff`, `.psd`, `.psb`, and `.webstudio`. Drop an SVG or WebStudio file on the page. **Add image as layer** places a picture on the artboard.

**Save document** writes a `.webstudio` file. That file keeps the objects, so the drawing can open again in VectorFool or PhotoFool.

**Export** writes SVG or PNG. SVG keeps sharp shapes. PNG writes pixels. If a file cannot keep every part of the drawing, VectorFool says so before the export writes the file.

[File formats](/vectorfool/files) lists what each kind keeps.

## What you need

- A current or previous major version of Chrome, Edge, Firefox, or Safari.
- WebAssembly, WebGL2, OffscreenCanvas, image decoding, and dialogs.

## Guides

- [Getting started](/vectorfool/start): draw a shape, edit a path, add type, and export.
- [File formats](/vectorfool/files): SVG, pictures, and WebStudio files.
- [Menus](/vectorfool/menus): every File, Edit, Object, View, and Help command.
- [Tools](/vectorfool/tools): every tool, its key, and the options bar.
- [Draw paths](/vectorfool/paths): anchors, handles, and turning a shape into a path.
- [Shapes](/vectorfool/shapes): draw, join, cut, and overlap.
- [Type](/vectorfool/type): fonts, boxes, and type on a path.
- [Objects, files, and view](/vectorfool/objects): arrange objects, tabs, appearance, and language.
- [Keyboard shortcuts](/vectorfool/shortcuts): the default keys.
- [Export](/vectorfool/export): SVG, PNG, and what each one leaves out.
