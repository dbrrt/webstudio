# Implementation Plan: Combining Layers

**Date**: 2026-12-25 | **Spec**: [spec.md](./spec.md)

## Summary

`clip` is a property of a layer, which both compositors follow. `merge.zig` draws the layers to join with the
reference compositor, one tile per step.

## Constitution Check

| Principle | Status | How |
|-----------|--------|-----|
| I. Browser-only, local-first | Pass | No new requests |
| II. Zig engine, thin shell | Pass | The shell adds menus, a checkbox and shader code |
| III. WebGL with a reference | Pass | All blend modes, groups, adjustments, masks and effects are compared in `tests/browser/combine.test.ts`; at most 1 step of difference |
| IV. One command registry | Pass | `layer.set` with `clip`, `layer.merge_down`, `layer.merge`, `layer.add_merged`, `document.flatten` |
| V. Non-destructive, fidelity | Partly | Clipping keeps pixels; merging does not, which is its purpose. A merged copy keeps the originals, and hidden layers are asked about |
| VI. Test-first | Pass | Engine and browser tests were written first and seen to fail |
| VII. Original work | Pass | Methods from general literature |

## Decisions

- **Clipped layers are drawn onto their base first**, and the result is then blended with what is below. Blending
  them one by one would let the color of the base show along soft edges.
- **Merging includes the opacity** in the pixels and keeps the blend mode of the lower layer. Where that mode is
  not Normal, or an adjustment is merged down, the look can change.
- **An adjustment cannot be a base**, because it has no shape of its own.
