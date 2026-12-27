---
title: Export a drawing
description: Save SVG, PNG, or a WebStudio file for later editing.
icon: download
---

**Export** (`Ctrl+E` or `⌘E`) can write SVG or PNG. SVG keeps sharp shapes. PNG writes pixels. A WebStudio file keeps the objects, so the drawing can be opened again in VectorFool or PhotoFool.

![The Export image dialog set to SVG](/vectorfool/export.png)

The dialog prepares the file first, so it can show the size before you save. Scale, and for PNG the other picture settings, sit in the same form.

## What SVG leaves out

If a file cannot keep every part of the drawing, VectorFool says so before the export writes the file.

- Layers with pixels or filters become pictures inside the file, which this editor leaves out when it opens SVG files.
- Text becomes shapes.
- Adjustment layers are left out.
- Layer styles are left out.
- Clipping and masks of shapes and groups are left out.

Save the WebStudio file as well to keep everything.

## PNG

PNG writes the artboard as pixels. Text, shapes, and styles become pixels. Use PNG when the next step needs a picture, and SVG when the next step needs sharp shapes.
