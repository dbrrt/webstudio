# Implementation Plan: Adjustments and Filters

**Date**: 2026-12-24 | **Spec**: [spec.md](./spec.md)

## Summary

Adjustments extend `adjust.zig` and one shader. Filters are in `filter.zig` and share one command.

## Constitution Check

| Principle | Status | How |
|-----------|--------|-----|
| I. Browser-only, local-first | Pass | No new requests to other servers |
| II. Zig engine, thin shell | Pass | Every change is made in `engine/src/`; the shell shows forms and panels |
| III. WebGL with a reference | Pass | Compared in `tests/browser/edit.test.ts`; filters change stored pixels, so there is one implementation |
| IV. One command registry | Pass | New commands with undo and exact replay; every action is in a menu |
| V. Non-destructive, fidelity | Partly | Adjustments are layers. **Filters change pixels**: editable filters need cached results per layer, which is left for later. Undo and a duplicated layer keep the original |
| VI. Test-first | Partly | Engine tests came before the code; browser tests and this document came after it |
| VII. Original work | Pass | Algorithms from general literature |

## Decisions

- **Blur is three box passes** with fractional edges, so that the cost does not depend on the radius.
- **Colors are premultiplied at 16 bits** in filters, so that transparent pixels do not bleed.
- **WebAssembly SIMD** is on. All supported browsers have it.
