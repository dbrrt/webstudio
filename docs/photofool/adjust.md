---
title: Adjustments
description: Change tone and colour with adjustment layers that stay editable.
icon: sliders-horizontal
---

Adjustments are layers of their own. Change them later, hide them, or mask them. **Image**, then **Adjustments**, applies an adjustment to the current pixels. **Layer**, then **New adjustment layer**, adds a layer that stays editable.

The Curves and Levels controls sit in Properties when that layer is chosen. The Histogram panel shows the tones of the picture.

![A Curves adjustment layer, with the curve in Properties](/photofool/curves.png)

![A Levels adjustment layer, with black point, white point, and midtones](/photofool/levels.png)

![A Hue and saturation layer, with Hue, Saturation, and Lightness](/photofool/hue.png)

## The adjustments

| Adjustment | What it changes |
| --- | --- |
| Levels | Black point, white point, gamma, and output range |
| Curves | A curve of input against output |
| Hue and saturation | Hue, saturation, and lightness |
| Brightness and contrast | Brightness and contrast |
| Exposure | Stops, offset, and gamma |
| Warmth and tint | Warmth and tint |
| Vibrance | Vibrance and saturation |
| Photo filter | A colour filter, with density, and an option to keep luminosity |
| Channel mixer | How much of each channel goes into red, green, and blue |
| Color balance | Shadows, midtones, and highlights |
| Black and white | How red, green, and blue become gray |
| Invert | Inverts the tones |
| Posterize | Reduces the number of tones |
| Threshold | Turns the picture into black and white at a level |
| Gradient map | Maps tones onto a gradient |
| Color lookup table | Applies a `.cube` file |

**Add adjustment: Color lookup table** opens a `.cube` file. A `.cube` file dropped on the page is used the same way.

## Automatic and match

**Automatic levels**, **Automatic contrast**, and **Automatic color** add an adjustment from the current picture. **Match colors of another layer** copies the colour of one pixel layer onto another. There must be another pixel layer to take colours from.

## Mask an adjustment

Add a mask to the adjustment layer, then paint on the mask. The adjustment then applies only where the mask shows. [Layers, masks, and styles](/photofool/layers) covers masks.
