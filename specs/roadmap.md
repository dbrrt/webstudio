# Roadmap: Waves 011 to 135

**Created**: 2026-12-25 | **Input**: "plan the next 125 waves"

Each wave is one slice with its own tests and one commit on `main`. A row is the specification of a small wave;
one that changes the file format, the engine interface or how layers are drawn also gets a folder in `specs/`.
The rules of the [constitution](../.specify/memory/constitution.md) apply to all of them.

**State**: empty is open, `done` is implemented and tested, `partly` says what is missing.

Not waves, because they need a person or another program: checks in Firefox, Safari and Edge, exported PSD files
in other editors, a review with a screen reader, and the usability trial.

## Blending

| Wave | What | Done when | State |
|------|------|-----------|-------|
| 011 | Add and linear burn modes | exact values; GPU and engine agree | done |
| 012 | Vivid, linear, pin light and hard mix modes | as above | done |
| 013 | Subtract, divide, darker and lighter color modes | as above; all modes survive PSD | done |
| 014 | Pass-through groups | an adjustment in such a group reaches the layers below it | done |
| 015 | Fill opacity apart from layer opacity | effects stay while the pixels fade | done |

## Color

| Wave | What | Done when | State |
|------|------|-----------|-------|
| 016 | Channel mixer | swapping two channels is exact | done |
| 017 | Warmth and tint | neutral settings change nothing | done |
| 018 | Photo filter with a color and density | keeps lightness when asked | done |
| 019 | Levels for each channel | old files open the same | done |
| 020 | Curves for each channel | old files open the same | done |
| 021 | Hue and saturation for one range of colors | other hues stay exact | |
| 022 | Gradient maps with several colors | two stops equal the old result | |
| 023 | Shadows and highlights | flat gray is unchanged | |
| 024 | Histogram panel | counts equal the number of pixels | |
| 025 | Automatic levels, contrast and color | a stretched ramp reaches both ends | |
| 026 | Color lookup tables from .cube files | the identity table changes nothing; damaged files are refused | |
| 027 | Match colors of another layer | mean and spread agree | |

## Filters

| Wave | What | Done when | State |
|------|------|-----------|-------|
| 028 | Box and surface blur | a hard edge survives surface blur | |
| 029 | Radial and zoom blur | the center stays sharp | |
| 030 | Lens blur with bright spots | a dot becomes a disc | |
| 031 | High pass | a flat area becomes middle gray | |
| 032 | Reduce noise while keeping edges | noise falls and an edge stays | |
| 033 | Unsharp presets and smart sharpen | no halo above the limit | |
| 034 | Clouds and noise textures | the same seed gives the same pixels | |
| 035 | Twirl, pinch and spherize | zero strength is exact | |
| 036 | Wave and ripple | zero strength is exact | |
| 037 | Polar coordinates | there and back is close | |
| 038 | Offset with wrap-around | a full turn is exact | |
| 039 | Lens distortion and vignette | zero is exact | |
| 040 | Halftone and dither | mean lightness is kept | |
| 041 | Oil and posterized edges | flat areas are unchanged | |
| 042 | Custom 5 × 5 kernel | the identity kernel is exact | |
| 043 | Repeat the last filter | one key, same settings | |

## Editable filters

| Wave | What | Done when | State |
|------|------|-----------|-------|
| 044 | Filters kept as a list on a layer | stored pixels never change | |
| 045 | Order, switch and mask editable filters | export equals the screen | |
| 046 | Cached results by tile | painting on a filtered layer stays in the frame budget | |
| 047 | Editable filters in files | round trip is equal | |

## Painting

| Wave | What | Done when | State |
|------|------|-----------|-------|
| 048 | Brush spacing, angle and roundness | a flat tip is flat | |
| 049 | Brush scatter and size variation | replays exactly by seed | |
| 050 | Tips from an image or selection | the stamp equals its source | |
| 051 | Brush presets | survive a reload and share as a file | |
| 052 | Airbrush build-up and flow | opacity stays the limit | |
| 053 | Stroke smoothing | the path ends at the pointer | |
| 054 | Straight lines with Shift | joins the last point | |
| 055 | Symmetry painting | both halves are equal | |
| 056 | Smudge brush | flat color is unchanged | |
| 057 | Color replacement brush | lightness is kept | |
| 058 | History brush | restores an earlier state exactly | |
| 059 | Pattern stamp and pattern fill | tiles without a seam | |
| 060 | Pencil with hard pixels | no soft edge | |
| 061 | Background and magic erasers | a chosen color goes, others stay | |

## Selections

| Wave | What | Done when | State |
|------|------|-----------|-------|
| 062 | Polygon lasso | closes on the first point | |
| 063 | Magnetic lasso | follows a hard edge within 1 pixel | |
| 064 | Quick selection brush | stops at an edge | |
| 065 | Color range | a chosen hue only | |
| 066 | Selections by lightness | smooth ends | |
| 067 | Saved selections | kept in files | |
| 068 | Quick mask editing | paint equals the selection | |
| 069 | Move and transform a selection | pixels stay | |
| 070 | Smooth a selection | removes specks | |
| 071 | Select subject offline | no download, or an honest refusal | |
| 072 | Refine edges of hair | soft edges improve on a test image | |

## Layers

| Wave | What | Done when | State |
|------|------|-----------|-------|
| 073 | Choose several layers | move and delete act on all | |
| 074 | Align and distribute | exact edges | |
| 075 | Link layers | linked ones move together | |
| 076 | Solid, gradient and pattern layers | editable, no stored pixels | |
| 077 | Find and filter layers | by name and kind | |
| 078 | Layer thumbnails | within the frame budget | |
| 079 | Color labels | kept in files | |
| 080 | Lock transparency, pixels or position | each refuses only its own | |
| 081 | Free transform with handles | matches the form's numbers | |
| 082 | Skew, distort and perspective | corners land exactly | |
| 083 | Mesh warp | an even mesh is exact | |
| 084 | Content-aware scale | a marked area keeps its shape | |
| 085 | Layer versions | switch between saved states | |

## Effects

| Wave | What | Done when | State |
|------|------|-----------|-------|
| 086 | Inner shadow and inner glow | stay inside the pixels | |
| 087 | Bevel | flat areas are unchanged | |
| 088 | Gradient and pattern overlay | follow the layer | |
| 089 | Outline inside, centered or outside | exact widths | |
| 090 | Blend modes for effects | GPU and engine agree | |
| 091 | Effects on groups | follow the group's shape | |
| 092 | Copy, paste and save styles | equal settings | |
| 093 | Effect sliders in steps | no wait above 50 ms | |

## Vector and text

| Wave | What | Done when | State |
|------|------|-----------|-------|
| 094 | Curved paths as shapes | edges are exact | |
| 095 | Pen tool | points and handles can be moved | |
| 096 | Join, cut and intersect shapes | known areas | |
| 097 | Polygon, star and arrow shapes | point counts | |
| 098 | Dashes, caps and joins | known lengths | |
| 099 | Gradient fills for shapes | follow the shape | |
| 100 | Text in a box with wrapping | no line is too wide | |
| 101 | Several styles in one text | round trip is equal | |
| 102 | Text on a path | letters stand upright to it | |
| 103 | Paragraph settings | exact distances | |
| 104 | Kerning tables and ligatures | known pairs | |
| 105 | Fonts with CFF outlines | damaged fonts are refused | |
| 106 | Text to shape | same pixels | |
| 107 | SVG export of shapes | opens again with equal shapes | |
| 108 | SVG import | scripts and links are never followed | |

## Workspace

| Wave | What | Done when | State |
|------|------|-----------|-------|
| 109 | Rulers and guides | kept in files | |
| 110 | Grid and snapping | lands on the exact pixel | |
| 111 | Measure tool | angle and distance | |
| 112 | Canvas rotation of the view | painting lands under the pointer | |
| 113 | History panel | one click to any step | |
| 114 | Navigator panel | follows the view | |
| 115 | Info and color readout | matches the engine | |
| 116 | Swatches and palettes | share as a file | |
| 117 | Color wheel and number entry | hex, RGB and HSL agree | |
| 118 | Changeable shortcuts | no duplicates | |
| 119 | Light appearance | passes the contrast checks | |
| 120 | Translations, German first | no text left out | |
| 121 | Touch gestures | two fingers zoom and pan | |

## Files

| Wave | What | Done when | State |
|------|------|-----------|-------|
| 122 | Export presets and layers as files | names are unique | |
| 123 | Slices and sprite sheets | exact areas | |
| 124 | Read and write TIFF | round trip; damaged files are refused | |
| 125 | GIF and animated frames | frame count and times | |
| 126 | AVIF where the browser has it | an honest refusal elsewhere | |
| 127 | Metadata: keep or remove | location is removed by default | |
| 128 | Text, shapes and effects from PSD | editable where possible | |
| 129 | Adjustment layers to and from PSD | same look within 2 steps | |
| 130 | PSB | large sizes and limits | |

## Depth and scale

| Wave | What | Done when | State |
|------|------|-----------|-------|
| 131 | 16-bit pixel storage | no banding in a gradient | |
| 132 | 16-bit PNG, TIFF and PSD | round trip is equal | |
| 133 | Embedded color profiles | known colors after conversion | |
| 134 | Command-line tool for recordings | same pixels as the browser | |
| 135 | Large documents under a memory limit | clear error, nothing lost | |
