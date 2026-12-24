# Feature Specification: Retouching and Layer Styles

**Created**: 2026-12-24

**Status**: Implemented

**Input**: "Work on the next 10 waves", read as the open tasks of feature 001 and its list of later
specifications.

## User Scenarios

### User Story 1 - Retouch (P1)

Someone removes a blemish with the clone or heal brush, and lightens, darkens, blurs or sharpens by hand.

### User Story 2 - Layer styles (P1)

Someone adds a shadow, glow, outline or color overlay that follows the layer as it changes.

## Requirements

- **FR-001**: Clone and heal MUST ask for a source, and show where they copy from.
- **FR-002**: Healing MUST keep the texture of the source and fit its colors to the surroundings.
- **FR-003**: Styles MUST NOT change stored pixels, and MUST look the same on screen and in exports.
- **FR-004**: Styles MUST stay up to date while someone paints.

## Out of scope

Copying from other layers, styles on groups, bevels, inner shadows, and blend modes for effects.
