# Feature Specification: PSD Export

**Created**: 2026-12-24

**Status**: Implemented

**Input**: "Work on the next 10 waves", read as the open tasks of feature 001 and its list of later
specifications.

## User Scenarios

### User Story 1 - Hand work to another program (P1)

Someone exports a PSD file and goes on with its layers in another editor.

**Acceptance**: opening the exported file here gives the same layers, and the same look within 1 step.

## Requirements

- **FR-001**: Layers, groups, names, masks, opacity, visibility and blend modes MUST be kept.
- **FR-002**: The dialog MUST say what will be lost before saving.
- **FR-003**: The file MUST contain a flattened image with the exact look.

## Out of scope

Text and shapes that stay editable, adjustment layers, native layer effects, saved selections, and PSB.
