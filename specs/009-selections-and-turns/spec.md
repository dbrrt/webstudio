# Feature Specification: Selections and Turning the Image

**Created**: 2026-12-25

**Status**: Implemented

**Input**: "Continue implementing next logical waves", read as gaps in what feature 001 set out, then its
list of later specifications.

## User Scenarios

### User Story 1 - Lift out what is selected (P1)

Someone copies or cuts the selected part of a layer to a layer of its own.

### User Story 2 - Refine a selection (P1)

Someone grows or shrinks a selection, selects a band along its edge, or starts from the shape of a layer
or mask.

### User Story 3 - Turn the image (P1)

Someone turns a photo that lies on its side, or mirrors it, with all its layers.

## Requirements

- **FR-001**: Soft selections MUST lift out pixels in proportion. A cut and its copy MUST NOT overlap.
- **FR-002**: Growing MUST round corners, and move straight edges by exactly the given distance.
- **FR-003**: Shrinking MUST NOT move edges that lie on the edge of the image.
- **FR-004**: Quarter turns and mirroring MUST be exact: four quarter turns give back the same pixels.
- **FR-005**: Turning MUST include masks, the selection and pixels outside the canvas, and MUST keep shapes
  and text editable.

## Out of scope

Turning the image by other angles, saved selections, and the system clipboard.
