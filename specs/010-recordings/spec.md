# Feature Specification: Recordings

**Created**: 2026-12-25

**Status**: Implemented

**Input**: "Continue implementing next logical waves", read as gaps in what feature 001 set out, then its
list of later specifications ("recorded actions, batch processing").

## User Scenarios

### User Story 1 - Record and play (P1)

Someone records the steps they make, gives them a name, and plays them on another image.

**Acceptance**: playing on a copy of the starting image gives the same pixels, as one undo step.

### User Story 2 - Many files (P1)

Someone plays a recording on several files and gets the results as PNG, JPEG or WebP.

### User Story 3 - Share (P2)

Someone saves a recording as a file, and another person opens it.

## Requirements

- **FR-001**: Every command that changes a document MUST be recordable, including brush strokes. Steps that
  were undone or canceled MUST NOT be in the recording.
- **FR-002**: Steps MUST work on documents with other layer numbers. A step refers to the
  chosen layer, the one chosen at the start, one made by the recording, or else to a layer by its name.
- **FR-003**: When a step fails or is canceled, the document MUST be as it was before playing, and the
  message MUST name the step.
- **FR-004**: Recordings stay in this browser. A damaged or foreign file MUST be refused with a message.
- **FR-005**: One file that fails MUST NOT stop the others.

## Limits

- Positions and sizes are in pixels, and are not adapted to the size of the other image.
- Adding an image as a layer, and creating, switching or closing documents, are not recorded.

## Out of scope

Editing the steps, percentages, conditions, and command-line use.
