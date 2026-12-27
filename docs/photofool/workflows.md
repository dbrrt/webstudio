---
title: Workflows
description: Layers, masks, selections, retouch, colour, crop, type, filters, and export.
icon: list-checks
---

PhotoFool menus are File, Edit, Image, Layer, Select, Filter, View, Window, and Help. [Menus](/photofool/menus) lists every command. **Find an action** (`Ctrl+K` or `⌘K`) finds every action by its name and shows its keys.

In this guide, Ctrl is Command on a Mac.

![Ridge at dusk open in PhotoFool](/photofool/editor.png)

## Adjust colour without changing the pixels

An adjustment layer sits above the picture and changes how it looks. The original pixels stay as they were.

1. Click the layer the adjustment should sit above.
2. Choose **Layer**, then **New adjustment layer**, then an adjustment such as Levels, Curves, Vibrance, or Hue and saturation.
3. Change the settings in Properties.

To write an adjustment into the current pixels instead, use **Image**, then **Adjustments**. [Adjustments](/photofool/adjust) lists every one.

![A Levels adjustment layer, with the histogram](/photofool/levels.png)

## Select part of a picture

Use one of these:

- **Box** (`M`) or **Oval** (`O`) for a rectangle or an ellipse.
- **Lasso** (`L`) to draw around something by hand.
- **Polygon** or **Magnetic** to click an outline. Magnetic follows an edge.
- **Quick select** to paint a selection.
- **Similar** (`W`) to pick nearby colours.
- **Select**, then **Select the subject**, to find the main subject.

Shift adds to the selection. Alt subtracts. Shift and Alt together keep the overlap. The options bar can also set New selection, Add, Subtract, or Overlap.

Then refine it:

- **Invert selection** (`Ctrl+I` or `⌘I`) swaps what is selected.
- **Grow**, **Shrink**, **Select a band along the edge**, **Feather**, **Smooth**, and **Refine edge** change the border.
- **Clear selection** (`Ctrl+D` or `⌘D`) removes it.

![An oval selection around the sun](/photofool/select.png)

[Selections](/photofool/select) covers saved selections, moving the outline, and painting on the selection.

## Mask a layer

A mask hides part of a layer without erasing it.

1. Click the layer in the Layers panel.
2. Choose **Layer**, then **Mask**, then **Add mask**.
3. Turn on **Paint mask**, then paint with black to hide and white to show. **Erase** also paints on a mask.

**Turn mask on or off** shows the layer as it is. This works on adjustment layers too, so you can limit an adjustment to one area.

## Retouch a photo

1. Choose a pixel layer.
2. For a spot, choose **Heal** (`J`) or **Clone** (`S`). Hold Alt and click where to copy from, then paint.
3. For tone, use **Lighten** (`K`) or **Darken** (`Q`).
4. For a small blur or a crisp edge, use **Blur** (`R`) or **Sharpen** (`P`).

[Paint and retouch](/photofool/paint) covers the brush, fill, patterns, and painting on a mask.

![The Clone tool and the Brush panel](/photofool/clone.png)

## Crop and resize

- **Crop** (`C`) cuts the canvas to a rectangle.
- **Crop to selection** uses the current selection.
- **Image size** resizes the picture. **Keep proportions, using the width** is on by default.
- **Canvas size** adds or removes room around the picture.
- **Turn image to the right**, **Turn image to the left**, and **Turn image upside down** rotate the whole document.

[Transform, crop, and size](/photofool/transform) covers layer handles, distort, and bend.

## Add and style text

![Text properties for the title](/photofool/text.png)

1. Choose **Text** (`T`).
2. Click for a point, or drag for a box that wraps the lines.
3. Type. Set the font, size, colour, alignment, letter spacing, and line height in Properties.

Text stays editable. **Add a font** loads a `.ttf` or `.otf` file. **Turn text into shape** converts the letters to outlines. After that they no longer change as type.

## Add a layer style

![A shadow on the title, with its settings in Properties](/photofool/style.png)

1. Click the layer.
2. Choose **Layer**, then **Layer style**, then an effect: Shadow, Glow, Outline, Color overlay, Inner shadow, Inner glow, Bevel, Gradient overlay, or Pattern overlay.
3. Adjust it in Properties.

**Copy layer style**, **Paste layer style**, **Save layer style**, and **Use a saved style** are in the same menu.

![Gaussian blur preview on the near ridge](/photofool/blur.png)

## Use filters

The Filter menu has Blur, Noise, Stylize, Distort, and Sharpen, plus Clouds and noise, Shadows and highlights, and Own kernel. Filter forms preview on the canvas as you change them. If there is a selection, the filter only changes the selected area.

Turn on **Keep new filters editable** to leave the filter on the layer. **Add filter mask** limits a kept filter to part of the layer.

## Export a picture

**Export** (`Ctrl+E` or `⌘E`) makes a copy for sharing. The layered document stays as it is.

1. Pick a format: PNG, JPEG, WebP, AVIF, GIF, TIFF, or PSD.
2. Choose the whole image, each layer, each slice, or a sheet of layers.
3. Set scale, quality, a fill behind transparent areas, trim, and photo information.
4. Check the preview and the file size, then save.

[Export](/photofool/export) lists every setting. Keep a `.webstudio` file as well if you want to open the same layers later.
