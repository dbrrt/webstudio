# Implementation Plan: PSD Export

**Date**: 2026-12-24 | **Spec**: [spec.md](./spec.md)

## Summary

`psd_write.zig` runs as a job, in the same steps as other exports.

## Constitution Check

| Principle | Status | How |
|-----------|--------|-----|
| I. Browser-only, local-first | Pass | No new requests to other servers |
| II. Zig engine, thin shell | Pass | Every change is made in `engine/src/`; the shell shows forms and panels |
| III. WebGL with a reference | Pass | Not affected |
| IV. One command registry | Pass | New commands with undo and exact replay; every action is in a menu |
| V. Non-destructive, fidelity | Pass | The native format keeps everything; the dialog lists what a PSD file does not |
| VI. Test-first | Partly | Engine tests came before the code; browser tests and this document came after it |
| VII. Original work | Pass | Written from the published format specification |

## Decisions

- **Effects become a layer** below the one they belong to, so that the look is kept.
- **Adjustment layers are left out** instead of approximated: the settings of other programs work
  differently, and nothing here could check the result.
- Checked with ImageMagick as a second reader: the flattened image is identical, and its own flattening
  of the layers differs by at most 1 step. **Not checked in Photoshop or other editors.**
