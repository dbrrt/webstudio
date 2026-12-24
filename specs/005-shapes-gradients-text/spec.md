# Feature Specification: Shapes, Gradients and Text

**Created**: 2026-12-24

**Status**: Implemented

**Input**: "Work on the next 10 waves", read as the open tasks of feature 001 and its list of later
specifications.

## User Scenarios

### User Story 1 - Shapes (P1)

Someone draws boxes, ovals and lines, and later changes their size, colors and corners.

### User Story 2 - Gradients (P1)

Someone fills a layer, mask or selected area with a straight or round gradient.

### User Story 3 - Text (P1)

Someone clicks, types, and changes font, size, alignment, spacing and color at any time.

## Requirements

- **FR-001**: Scaling and rotating shapes and text MUST keep their edges sharp.
- **FR-002**: Painting on them MUST be refused, with a hint to turn them into pixels first.
- **FR-003**: A document MUST show its text also where the font is missing. Editing then says which step helps.
- **FR-004**: Damaged fonts MUST be refused without a crash.
- **FR-005**: Everything MUST also work without a pointer, by form or panel.

## Out of scope

Paths with curves, text on a path, OpenType fonts with CFF outlines, hinting, ligatures, and scripts that
need shaping or run right to left. These scripts show unconnected or misplaced letters.
