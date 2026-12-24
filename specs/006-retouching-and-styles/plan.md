# Implementation Plan: Retouching and Layer Styles

**Date**: 2026-12-24 | **Spec**: [spec.md](./spec.md)

## Summary

Retouching is an effect of the existing brush, worked out from the layer as it was before the stroke.
Styles are drawn by `style.zig` into planes next to the pixels, which both compositors show.

## Constitution Check

| Principle | Status | How |
|-----------|--------|-----|
| I. Browser-only, local-first | Pass | No new requests to other servers |
| II. Zig engine, thin shell | Pass | Every change is made in `engine/src/`; the shell shows forms and panels |
| III. WebGL with a reference | Pass | Effects are drawn once, by the engine; compared in `tests/browser/draw.test.ts` with at most 1 step of difference |
| IV. One command registry | Pass | New commands with undo and exact replay; every action is in a menu |
| V. Non-destructive, fidelity | Partly | Styles are non-destructive; retouching changes pixels, as painting does |
| VI. Test-first | Partly | Engine tests came before the code; browser tests and this document came after it |
| VII. Original work | Pass | Methods from general literature |

## Decisions

- **Healing finishes when the stroke ends**, because it needs the whole outline. Until then it shows a copy.
- **Only what changed is drawn again**, at most once per frame. A 60 px stroke with a 12 px shadow went
  from 38 to 4 ms per point.
- **A mask also hides the effects**, and effects lie below the pixels in Normal mode.
