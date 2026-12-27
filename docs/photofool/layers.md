---
title: Layers, masks, and styles
description: Stack layers, hide parts with a mask, and keep styles editable.
icon: layers
---

A PhotoFool document is a stack of layers. The Layers panel lists the top layer first. A layer can hold pixels, text, a fill, or an adjustment. A WebStudio file from VectorFool can also bring shapes, which PhotoFool can move, style, and turn into pixels.

![The Layers panel, with Contrast, Title, ridges, Sun, Glow, Sky, and Background](/photofool/layers.png)

![Mask controls in Properties after Add mask](/photofool/mask.png)

Ctrl-click or Shift-click in the Layers panel chooses more than one layer. Drag a layer to change the order. Double-click the name to rename it. **Find** and the kind filter narrow the list.

## Add, copy, and group

| Action | Keys | What it does |
| --- | --- | --- |
| Add layer | `Shift+L` | Adds an empty pixel layer |
| New fill layer | Layer menu | Adds a colour, a gradient, or a pattern that fills the canvas |
| Add text | Layer menu | Adds a text layer |
| Duplicate layer | `Ctrl+J` or `⌘J` | Copies the current layer |
| Group layers | `Ctrl+G` or `⌘G` | Puts the chosen layers in a group |
| Move layer out of its group | Layer menu | Lifts the layer out of its group |
| Clip to layer below | `Ctrl+Shift+G` or `⌘⇧G` | Shows a layer only where the layer below has pixels |
| Delete layer | `Shift+Delete` | Deletes the chosen layers |
| Move layer up, Move layer down | `Shift+↑`, `Shift+↓` | Changes the stacking order |

## Blend, opacity, and locks

Each layer has a blend mode, **Layer opacity**, and, when a style is on, **Opacity without effects**. A group can use **Pass through**, unless it has a style.

Blend modes: Normal, Multiply, Screen, Overlay, Darken, Lighten, Color dodge, Color burn, Hard light, Soft light, Difference, Exclusion, Hue, Saturation, Color, Luminosity, Add, Linear burn, Vivid light, Linear light, Pin light, Hard mix, Subtract, Divide, Darker color, and Lighter color.

**Lock** can lock the whole layer, its transparency, its pixels, or its position. **Align** lines up edges or centres against the selection, the chosen layers, or the canvas. **Even gaps** needs at least three chosen layers. Linked layers move together. A colour label can be none, red, orange, yellow, green, blue, violet, or gray. **Frame time of layer** sets how long a layer shows in a GIF. With 0, a layer shows in all frames.

## Masks

**Add mask** hides part of a layer and leaves the pixels in place. Paint on the mask to change what shows. **Turn mask on or off** shows the layer as it is. **Delete mask** removes it. **Select what the mask shows** turns the visible part into a selection.

## Layer styles

**Layer style** adds Shadow, Glow, Outline, Color overlay, Inner shadow, Inner glow, Bevel, Gradient overlay, or Pattern overlay. Styles follow the layer when it moves. Pattern overlay needs a pattern first: select an area and choose **Make a pattern from the selection**.

Copy, paste, save, use, open, and manage styles from the Layer menu. Styles open from a `.json` file.

## Versions

**Save version of the layers** keeps which layers show, where they are, and how they are blended and styled. The same name replaces an earlier version. **Switch to or delete a version** brings one back or removes it.

## Merge and flatten

| Action | Keys | What it does |
| --- | --- | --- |
| Merge with layer below | `Ctrl+Shift+E` or `⌘⇧E` | Joins the layer with the one below |
| Merge group, mask and effects | Layer menu | Turns a group, a mask, or styles into pixels |
| Add merged copy of everything | Layer menu | Adds one pixel layer of the whole picture |
| Flatten image | Layer menu | Joins every layer into one |
| Turn shape, text or fill into pixels | Layer menu | Rasterizes a generated layer |

Hidden layers are named before a merge deletes them. You can undo the merge.
