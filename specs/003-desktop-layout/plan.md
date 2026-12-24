# Implementation Plan: Desktop Layout

**Branch**: `002-bolt-web-api` | **Date**: 2026-12-24 | **Spec**: [spec.md](./spec.md)

## Summary

Only the shell changes. `web/src/menus.ts` arranges the existing actions into menus as data, and
`Menus.svelte` draws them. The page becomes a grid of menu bar, options, tools, image, panels and status.

## Constitution Check

| Principle | Status | How |
|-----------|--------|-----|
| I. Browser-only, local-first | Pass | No new requests or dependencies |
| II. Zig engine, thin shell | Pass | Interface only |
| III. WebGL with a reference | Pass | Not affected |
| IV. One command registry | Pass | Menus run the same actions as buttons, shortcuts and the finder |
| V. Non-destructive, fidelity | Pass | Adjustments in the Image menu are adjustment layers |
| VI. Test-first | Pass | Tests in `web/src/menus.test.ts` and `tests/browser/layout.test.ts` were written first and failed |
| VII. Original work | Pass | Conventional arrangement; own icons, colors and wording |

## Decisions

- **Click-away is swallowed.** A transparent layer closes the menu, so that the click does not paint.
- **Options do not wrap.** The bar scrolls sideways instead, so that the canvas keeps its size.
- **Tool keys** M (box), W (similar) and G (fill) replace R, S and F, to match other editors.
