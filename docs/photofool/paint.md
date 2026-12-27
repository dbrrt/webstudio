---
title: Paint and retouch
description: Brushes, fill, clone, heal, and patterns on a pixel layer.
icon: paintbrush
---

Choose a pixel layer, then paint. If no layer is chosen, PhotoFool asks you to choose one first. Clone, heal, and the other retouch tools work on pixels. Turn off painting on the mask or selection before you use them.

![The Paint tool, its options bar, and the Brush panel](/photofool/paint.png)

## Brush

The options bar sets size, hardness, opacity, and pen pressure. The Brush panel sets the rest:

| Setting | What it does |
| --- | --- |
| Tip | Round, or a tip made from a selection |
| Spacing | Distance between stamps, as a share of the size |
| Angle, Roundness | Turns and flattens the tip |
| Scatter | Spreads stamps away from the stroke |
| Size variation | Changes size along the stroke |
| Flow | How much paint each stamp adds |
| Smoothing | Evens the path of the stroke |
| Keep painting while held still | Adds paint while the pointer stays in place |
| Symmetry | Off, Left and right, Top and bottom, All four corners, or Around the middle |

A stroke can mirror across an axis or around the middle. Around the middle, **Turns** sets how many copies. Shift joins the last stroke to the next one with a straight line.

**Edit**, then **Brushes**, saves a brush, manages saved brushes, opens brushes from a `.json` file, makes a tip from the selection, deletes the tip in use, makes a pattern from the selection, deletes the pattern in use, and resets the brush.

## Pencil, erase, fill, and gradient

**Pencil** (`F`) paints hard pixels. **Erase** (`E`) removes pixels, or paints on a mask.

**Fill** (`G`) floods nearby colours, fills with a pattern, or erases. Tolerance and Connected only sit in the options bar. Patterns work on pixels. **Fill with the current color** (`Shift+F`) fills the layer or the selection. **Fill with the second color** and **Fill with the current pattern** are in the Edit menu. **Clear pixels** (`Delete`) empties them.

**Gradient** (`A`) runs from the main colour to the second colour, or fades out. Drag from where the gradient starts to where it ends. **Gradient over the layer** in the Edit menu asks for numbers.

![The Gradient tool and the Color panel](/photofool/gradient.png)

## Clone, heal, and retouch

![The Clone tool, with Alt-click to set the source](/photofool/clone.png)

**Clone** (`S`) and **Heal** (`J`) copy from a source. Hold Alt and click where to copy from, then paint. A small ring shows where the pixels come from. **Set where to copy from** in the Edit menu asks for numbers.

**Lighten** (`K`) and **Darken** (`Q`) change tone under the brush. **Blur** (`R`), **Sharpen** (`P`), and **Smudge** change the pixels they pass over. **Replace color** paints over a picked colour. **Bring back** restores pixels from an earlier History state; choose the state in the options bar. **Paint pattern** repeats a pattern made from a selection. **Erase color** removes the colour you start on.

## Where paint goes

Painting can target the pixels, a mask, a filter mask, or the selection.

| Target | How to choose it |
| --- | --- |
| Pixels | Default |
| Mask | **Paint mask** in Properties, or **Paint on mask or on layer** |
| Filter mask | **Paint filter mask**, or **Paint on filter mask or on layer** |
| Selection | **Paint on the selection**. Painting selects, and the eraser takes away. **Finish** leaves that mode. |

A hidden layer cannot be changed until you show it. A locked layer refuses paint on its pixels.
