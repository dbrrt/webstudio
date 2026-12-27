---
title: Selections
description: Select by shape, colour, or edge, then grow, feather, and save the selection.
icon: square-dashed
---

A selection limits paint, fill, filters, and crop. The marching outline shows what is selected.

![An oval selection around the sun, with Navigator and History open](/photofool/select.png)

## Make a selection

| Action | Keys or menu | What it does |
| --- | --- | --- |
| Select all | `Ctrl+A` or `⌘A` | Selects the canvas |
| Clear selection | `Ctrl+D` or `⌘D` | Removes the selection |
| Invert selection | `Ctrl+I` or `⌘I` | Swaps what is selected |
| Select an area by numbers | Select menu | Asks for a rectangle |
| Box, Oval, Lasso, Polygon, Magnetic, Quick select, Similar | Tools | Draw or pick the area |
| Select the subject | Select menu | Finds the main subject |
| Select a hue | Select menu | Starts with the hue of the main colour. Grays are left out. |
| Select by lightness | Select menu | From 0 for black to 100 for white |
| Select the shape of the layer | Select menu | Uses the layer's opaque pixels |
| Select what the mask shows | Select menu | Uses the mask |

Shift adds. Alt subtracts. Shift and Alt together keep the overlap. Hue and lightness forms preview on the canvas.

## Change the border

| Action | What it does |
| --- | --- |
| Grow selection | Moves the border outward by a number of pixels |
| Shrink selection | Moves the border inward |
| Select a band along the edge | Keeps a band of a given width |
| Feather selection | Softens the edge by a radius |
| Smooth selection | Removes specks and rounds corners |
| Refine edge of selection | Finds hair and other soft edges by their colour. The radius has to reach over all of them. |

## Move the outline

Drag inside a selection with a select tool to move the outline. **Move selection by an exact distance** asks for pixels. **Scale and rotate selection** changes the outline without moving the pixels.

**Paint on the selection** lets a brush edit the selection itself. Painting selects, and the eraser takes away.

## Save and lift

**Save selection** keeps a named selection in the document. The same name replaces an earlier one. **Load or delete a saved selection** brings it back, adds it, subtracts it, keeps the overlap, or deletes it.

**Copy selection to new layer** and **Cut selection to new layer** lift the selected pixels. **Crop to selection** cuts the canvas to the selection.
