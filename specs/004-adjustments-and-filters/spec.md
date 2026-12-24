# Feature Specification: Adjustments and Filters

**Created**: 2026-12-24

**Status**: Implemented

**Input**: "Work on the next 10 waves", read as the open tasks of feature 001 and its list of later
specifications.

## User Scenarios

### User Story 1 - More adjustments (P1)

Someone corrects a photo with exposure, vibrance, color balance, black and white, invert, posterize,
threshold and gradient map, as layers that stay editable.

### User Story 2 - Filters (P1)

Someone blurs, sharpens, cleans up or stylizes a layer, its mask or a selected area, and sees the result
while setting the values.

**Acceptance**: cancelling the form restores the image, and applying it is one undo step.

## Requirements

- **FR-001**: Adjustments MUST look the same on screen and in exports, within the tolerance in feature 001.
- **FR-002**: Filters MUST respect the selection, and work on masks.
- **FR-003**: A filter MUST NOT darken the edges of a layer that fills the canvas.
- **FR-004**: Noise MUST be the same when its command is replayed.
- **FR-005**: A long filter MUST leave the interface usable, show its progress, and be possible to cancel.

## Out of scope

Filters that stay editable.
