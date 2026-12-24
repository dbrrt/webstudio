# Implementation Plan: Shapes, Gradients and Text

**Date**: 2026-12-24 | **Spec**: [spec.md](./spec.md)

## Summary

A node can have a source: a shape or text, and a matrix. `source.zig` draws it into the node's pixels, so
nothing else has to know about it. `raster.zig` fills outlines and `font.zig` reads TrueType.

## Constitution Check

| Principle | Status | How |
|-----------|--------|-----|
| I. Browser-only, local-first | Pass | No new requests to other servers |
| II. Zig engine, thin shell | Pass | Every change is made in `engine/src/`; the shell shows forms and panels |
| III. WebGL with a reference | Pass | Shapes and text are ordinary pixels for the renderer |
| IV. One command registry | Pass | New commands with undo and exact replay; every action is in a menu |
| V. Non-destructive, fidelity | Pass | Shapes and text stay editable; a gradient changes pixels, like a fill |
| VI. Test-first | Partly | Engine tests came before the code; browser tests and this document came after it |
| VII. Original work | Pass | Liberation Sans is under the SIL Open Font License 1.1 and unmodified; recorded in `THIRD_PARTY.md` |

## Decisions

- **Exact area coverage** instead of sampling, for smooth edges in one pass.
- **Two fonts are bundled** (413 KB compressed), because browsers do not give programs the bytes of
  system fonts without a permission that only some of them offer. More can be added as `.ttf` files; they
  are not stored in the document.
- **Fonts load when text is first used.** The service worker caches them, so text works offline.
