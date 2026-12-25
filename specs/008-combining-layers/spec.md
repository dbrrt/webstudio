# Feature Specification: Combining Layers

**Created**: 2026-12-25

**Status**: Implemented

**Input**: "Continue implementing next logical waves", read as gaps in what feature 001 set out, then its
list of later specifications.

## User Scenarios

### User Story 1 - Clip a layer to the one below (P1)

Someone limits a texture, photo or adjustment to the shape of the layer below, without making a mask.

**Acceptance**: moving or painting the lower layer changes what shows, and no stored pixels change.

### User Story 2 - Merge (P1)

Someone who is done with some layers joins them: with the layer below, a whole group, or everything. They
can also add a merged copy and keep the originals.

**Acceptance**: with Normal blending, merging does not change how the image looks by more than 1 step.

## Requirements

- **FR-001**: Several layers in a row can be clipped to one. They MUST keep its transparency, and its
  opacity and blend mode MUST apply to the result.
- **FR-002**: Clipping MUST look the same on screen and in exports, within the tolerance in feature 001.
- **FR-003**: Clipping MUST be kept in native and PSD files, in both directions.
- **FR-004**: Merging MUST run in steps, show progress, and be possible to cancel.
- **FR-005**: Merging MUST keep pixels outside the canvas, except when flattening the whole image.
- **FR-006**: Before hidden layers are lost by merging, the person MUST be asked.

## Rules

- A layer is clipped to the nearest one below it, in the same group, that is not clipped itself. Where
  that is an adjustment, or where there is none, clipping has no effect.
- When the lower layer is hidden, so are those clipped to it.
- A layer added between clipped ones is clipped too.
- Merging down takes along what is clipped to either layer.

## Out of scope

Choosing several layers at once.
