---
title: Filters
description: Preview a filter, keep it editable, and mask where it applies.
icon: sparkles
---

Filters show their result while you change the settings. **Keep new filters editable** leaves the filter on the layer, so you can change it later. **Apply filters to the pixels** writes the result into the pixels. **Repeat the last filter** (`Ctrl+Shift+F` or `⌘⇧F`) runs the last filter again.

If there is a selection, a filter that writes into the pixels only changes the selected area. A kept filter sits in Properties, where you can change it, hide it, or remove it.

![Halftone preview on the near ridge, with the filter form open](/photofool/filter.png)

![Gaussian blur preview, with the radius form open](/photofool/blur.png)

## Blur

| Filter | Main settings |
| --- | --- |
| Gaussian blur | Radius |
| Motion blur | Distance and angle |
| Box blur | Radius |
| Surface blur | Radius, and how strong an edge to keep |
| Radial blur | Turning or Outward, amount, and centre |
| Lens blur | Radius and bright spots |

## Noise

| Filter | Main settings |
| --- | --- |
| Add noise | Amount, and whether the noise is the same for all colours |
| Reduce noise | Lightness and colour strength |
| Reduce specks | Radius |

## Stylize

| Filter | Main settings |
| --- | --- |
| Emboss | Light direction, height, and amount |
| Find edges | None |
| Drawn edges | Radius and darkness of lines |
| Oil paint | Radius and tones |
| Pixelate | Block size |
| Halftone | Distance of dots, angle, and colour |
| Dither | Levels per colour, Pattern or Random |

## Distort

| Filter | Main settings |
| --- | --- |
| Twirl | Angle and radius |
| Pinch | Amount; below 0 goes outward |
| Spherize | Amount; below 0 is hollow |
| Waves | Height, length, direction, and start |
| Ripples | Height and length |
| Polar coordinates | Bend into a circle, or unroll a circle |
| Lens correction | Bend lines and darken corners |
| Offset | Right and down |

## Sharpen

| Filter | Main settings |
| --- | --- |
| Sharpen | Amount, radius, and a threshold. Presets: Screens, Print, Portraits, Soft photos |
| Smart sharpen | Amount, radius, and largest halo |
| High pass | Radius |

Clouds and noise, Shadows and highlights, and Own kernel sit on the Filter menu as well. Clouds and noise can be Clouds, Ridges, or Grain. Own kernel takes 5 rows of 5 weights, a divisor, and a value to add.

## Filter mask

**Add filter mask** limits a kept filter to part of the layer. Paint on the filter mask the same way as on a layer mask. **Paint filter mask** in Properties switches the brush to that mask. **Delete filter mask** removes it.
