# Implementation Plan: Recordings

**Date**: 2026-12-25 | **Spec**: [spec.md](./spec.md)

## Summary

`recorder.svelte.ts` listens to the commands that the engine has carried out, and plays them again through the
same registry.

## Constitution Check

| Principle | Status | How |
|-----------|--------|-----|
| I. Browser-only, local-first | Pass | Recordings are kept in the browser's local storage and in files that the person saves |
| II. Zig engine, thin shell | Pass | The recorder holds commands, not document state; the engine checks every value when a step is played |
| III. WebGL with a reference | Pass | Not affected |
| IV. One command registry | Pass | Playing uses only registered commands, and gives the same pixels |
| V. Non-destructive, fidelity | Pass | Playing is one undo step; files that are worked on stay as they are |
| VI. Test-first | Pass | Engine and browser tests were written first and seen to fail |
| VII. Original work | Pass | No outside code |

## Decisions

- **Layers are referred to by their role**, not their number: the chosen one, the one chosen at the start, or the
  n-th one made. Only other layers need a matching name.
- **One undo step** comes from giving all steps the same `coalesce` value.
- **Results are separate downloads.** Browsers may ask once whether to allow several.
