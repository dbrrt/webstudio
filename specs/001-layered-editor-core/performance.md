# Performance

**Reference machine**: Intel Core Ultra 7 165H with its built-in Arc graphics, Linux, Chrome 150.
**Document**: 4000 × 3000, 10 layers, 7 of them with blend modes or reduced opacity, on a 1640 × 952 canvas.
**Command**: `GPU=1 WINDOW=1920,1080 bun tests/browser/measure.ts`, 2026-12-24.

Times include waiting for the GPU to finish. The budget is 16.7 ms at the 95th percentile.

| Action | Median | 95th percentile | Budget |
|--------|--------|-----------------|--------|
| Paint, 40 px brush at 100% | 3.6 ms | 9.8 ms | Met |
| Paint, 200 px brush at 100% | 7.1 ms | 11.2 ms | Met |
| Paint, 200 px brush, fitted | 7.0 ms | 10.1 ms | Met |
| Pan at 100% | 7.9 ms | 26.7 ms | **Missed** when a row or column of new tiles is uploaded |
| Zoom | 19 to 34 ms | 34 to 76 ms | **Missed**; varied between runs |

PNG export of this document takes about 4 seconds and blocks the interface. The compressed download is
223 KB of the 5 MB allowed.

Next steps: upload tiles just outside the view ahead of time, and composite at reduced resolution while
a zoom is in progress.
