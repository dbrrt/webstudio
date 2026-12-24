# Performance

**Reference machine**: Intel Core Ultra 7 165H with its built-in Arc graphics, Linux, Chrome 150.

## Frames

**Document**: 4000 × 3000, 10 layers, 7 of them with blend modes or reduced opacity, on a 1566 × 853 canvas.
**Command**: `GPU=1 WINDOW=1920,1080 bun tests/browser/measure.ts`, 2026-12-24, two runs with other programs busy.

Times include waiting for the GPU to finish. The budget is 16.7 ms at the 95th percentile.

| Action | Median | 95th percentile | Budget |
|--------|--------|-----------------|--------|
| Paint, 40 px brush at 100% | 2.7 ms | 5.8 and 6.3 ms | Met |
| Paint, 200 px brush at 100% | 6.2 ms | 10.1 and 9.8 ms | Met |
| Paint, 200 px brush, fitted | 12.6 and 8.0 ms | 33.2 and 11.7 ms | Met in 3 of 4 runs that day; the slow one shared the machine with tests |
| Pan at 100% | 3.9 and 3.1 ms | 9.2 and 7.5 ms | Met |
| Zoom, first pass of each run | 7.7 and 5.6 ms | 18.2 and 15.7 ms | Met in 1 of 2 |
| Zoom, second pass of each run | 6.4 and 6.1 ms | 13.9 and 11.4 ms | Met |

After a zoom, the sharp image is prepared over about 80 frames. The longest of them took 66 to 76 ms.

## Work that blocks the interface

WebAssembly on a 4000 × 3000 layer, in milliseconds, one run each. The interface waits during these.

| Action | Time | Action | Time |
|--------|------|--------|------|
| Fill, solid / half opaque | 54 / 469 | Sharpen | 1725 |
| Fill of similar colors | 629 | Add noise | 1017 |
| Gradient | 1214 | Reduce specks, 2 / 10 px | 2246 / 4884 |
| Gaussian blur, 4 / 100 px | 1140 / 1080 | Pixelate | 718 |
| Motion blur, 20 / 200 px | 980 / 3480 | Find edges / Emboss | 1741 / 983 |
| Shadow on a 3000 × 2500 oval | 705 | Same, 100 px soft and with outline | 1632 |

One point of a 60 px stroke on a layer with a 12 px shadow takes 4.1 ms at the 95th percentile.

## Export and save

These run in steps of about 6 ms, and the interface stays usable. Exporting 2400 × 1800 pixels with 4
layers took 652 ms with a longest interruption of 18.8 ms. The compressed download is 732 KB of the 5 MB
allowed, 413 KB of it for the two fonts.

Next step: run filters in steps as well.
