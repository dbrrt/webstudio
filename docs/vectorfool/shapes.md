---
title: Shapes
description: Draw shapes, then join, cut, or keep the overlap.
icon: shapes
---

Drag to draw a rectangle, ellipse, polygon, star, or line. A rectangle can have rounded corners. A polygon and a star have a side count. Shift keeps equal sides, or a line in steps of 45 degrees.

![The disc selected, with width, height, and fill in Properties](/vectorfool/shapes.png)

**Add shape by numbers** places a shape at an exact left, top, width, and height. It can also place an arrow.

## Combine

![The disc after Join, with the star joined into it](/vectorfool/join.png)

Choose two or more shape layers. Ctrl-click or Shift-click in the Layers panel adds a layer. Then **Object**, then **Shapes**:

| Menu item | Action name | Result |
| --- | --- | --- |
| Join | Join shapes | Makes one shape |
| Cut out | Cut upper shapes out of the lowest | Cuts the upper shapes out of the lowest |
| Overlap only | Keep where shapes overlap | Keeps where they overlap |
| Without the overlap | Keep where shapes do not overlap | Keeps where they do not overlap |

If fewer than two shape layers are chosen, VectorFool asks you to choose two or more first.

**Turn into path** keeps the outline and lets Direct Selection edit the points.

## Fill, outline, and style

Fill, outline, gradient, line width, and dashes sit in Properties. A fill can be a solid colour or a gradient. A layer style such as a shadow follows the shape when it moves. Styles belong to the same Layer style list PhotoFool uses: Shadow, Glow, Outline, and the rest.

A shape is a layer with one fill and one stroke. **Turn shape, text or fill into pixels** is a PhotoFool command. VectorFool keeps the shape editable.
