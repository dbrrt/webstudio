# Implementation Plan: Selections and Turning the Image

**Date**: 2026-12-25 | **Spec**: [spec.md](./spec.md)

## Summary

New commands on the existing selection and transform code.

## Constitution Check

| Principle | Status | How |
|-----------|--------|-----|
| I. Browser-only, local-first | Pass | No new requests |
| II. Zig engine, thin shell | Pass | The shell adds menus and forms |
| III. WebGL with a reference | Pass | Only stored pixels change, so there is one implementation |
| IV. One command registry | Pass | `layer.copy_selection`, `select.grow`, `select.shrink`, `select.border`, `select.from_layer`, `document.rotate`, `document.flip` |
| V. Non-destructive, fidelity | Pass | Turning rearranges pixels without changing them; shapes and text are drawn again |
| VI. Test-first | Pass | Engine and browser tests were written first and seen to fail |
| VII. Original work | Pass | The distance transform follows Meijster, Roerdink and Hesselink (2000) |

## Decisions

- **Growing uses exact distances**, so its time does not depend on the radius.
- **Right angles skip resampling.** Turning a layer by 90° uses the same path.
- **These run at once**, because the slowest takes about 0.3 s on 12 megapixels; see
  [performance.md](../001-layered-editor-core/performance.md).
