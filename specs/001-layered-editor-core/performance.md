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

Measured again on 2026-12-25, after clipping was added, in one run on a quieter machine. The 95th percentiles
were 3.3, 5.2 and 6.1 ms for the three kinds of painting and 4.8 ms for panning.

After a zoom, the sharp image is prepared over about 80 frames. The longest of them took 66 to 76 ms.

## Filters, fills and gradients

These run in steps, show their progress and can be canceled. Measured in Chrome on a 4000 × 3000 layer,
with software drawing, while other programs kept the computer busy; the total times are therefore 2 to 3
times longer than on an idle one. The longest wait is the longest time in which the interface could not
react. The first 30 ms of a change are one piece, so that short changes finish at once.

| Action | Total | Longest wait | Next longest |
|--------|-------|--------------|--------------|
| Gaussian blur, 4 px | 1874 to 2656 ms | 42 ms | 13 ms |
| Motion blur, 200 px | 5654 ms | 36 ms | 15 ms |
| Reduce specks, 10 px | 11073 ms | 43 ms | 13 ms |
| Gradient | 910 ms | 31 ms | 8 ms |
| Fill, half opaque | 668 ms | 32 ms | 8 ms |
| Fill of similar colors | 1465 ms | 35 ms | 15 ms |

Showing the result afterwards took another 52 ms. Run in turns with the version before, the new one
needs between 38% less time (reduce specks) and 15% more (Gaussian blur); a plain solid fill went from
76 to 104 ms.

Merging works the same way. On 2026-12-25, joining a 4000 × 3000 layer with the one below took 798 ms with a
longest wait of 44 ms, and flattening both took 784 ms with 33 ms.

## Work that still blocks the interface

On the same size of layer: selecting similar colors, and changing the layer effects of a very large layer
(0.7 s for a shadow on a 3000 × 2500 oval, 1.6 s for a 100 px soft one with an outline). The engine can
already draw effects in steps; the sliders in the panel do not use that yet.

So do these, measured on 2026-12-25 with a 3300 × 2300 oval on 4000 × 3000 pixels: growing 317 ms, shrinking
164 ms, a band along the edge 334 ms, feathering 305 ms, cutting to a new layer 71 ms, and turning two layers
98 ms.

One point of a 60 px stroke on a layer with a 12 px shadow takes 4.1 ms at the 95th percentile.

## Export and save

These run in steps of about 6 ms, and the interface stays usable. Exporting 2400 × 1800 pixels with 4
layers took 652 ms with a longest interruption of 18.8 ms. The compressed download is 735 KB of the 5 MB
allowed, 413 KB of it for the two fonts.
