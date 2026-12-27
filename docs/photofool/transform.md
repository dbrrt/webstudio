---
title: Transform, crop, and size
description: Scale, turn, distort, and bend a layer, or change the canvas.
icon: scaling
---

Layer transforms change one layer, or the chosen layers together. Image commands change the whole document.

![Transform handles on the near ridge](/photofool/transform.png)

![Two named slices across the canvas](/photofool/slices.png)

![The Crop tool on Ridge at dusk](/photofool/crop.png)

![The Image size form, with Keep proportions](/photofool/size.png)

## Layer

| Action | Keys | What it does |
| --- | --- | --- |
| Scale and rotate layer | `Ctrl+T` or `⌘T` | Asks for width, height, and rotation clockwise |
| Transform layer with handles | Transform tool | Puts handles on the layer |
| Distort layer by numbers | Edit, Transform | Sets where the four corners go |
| Bend layer | Edit, Transform | Bends the pixels into Arc, Wave, Bulge, or Rise to the right |
| Content-aware scale | Edit, Transform | Changes the size and keeps a selected area's shape |
| Flip layer left to right | Edit, Transform | Mirrors the layer |
| Flip layer top to bottom | Edit, Transform | Mirrors the layer |
| Move layer by an exact distance | Layer, Arrange | Asks for pixels right and down |

The Transform tool has three handle modes: **Scale and rotate**, **Move corners**, and **Bend a mesh**. Shift keeps the proportions. Alt keeps the middle. Escape during a drag takes that drag back.

Content-aware scale needs a pixel layer. If nothing is selected, plain areas change the most. Select an area first to keep its shape.

## Canvas

**Crop** (`C`) cuts the canvas to a rectangle. **Crop to selection** uses the current selection.

**Image size** resizes the picture. **Keep proportions, using the width** is on by default. **Canvas size** adds or removes room around the picture without scaling it.

**Turn image to the right**, **Turn image to the left**, and **Turn image upside down** rotate the whole document. **Flip image left to right** and **Flip image top to bottom** mirror it.

A side can be at most 16384 pixels. The whole document can be at most 100 megapixels.

## Colour depth

**Image**, then **Color depth**, sets **8 bits per channel** or **16 bits per channel**. PNG, TIFF, and PSD can keep 16 bits on export. JPEG, WebP, AVIF, and GIF cannot.

## Slices

**Slice** draws named parts of the image. **Slice from the selection** names a slice from the current selection. **Slices between the guides** cuts the canvas on the guides. **Change or remove a slice** edits the name or deletes one. **Remove all slices** clears them. Export can write each slice as a file.
