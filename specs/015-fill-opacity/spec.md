# Feature Specification: Opacity without Effects

**Created**: 2026-12-25 | **Status**: Implemented | **Input**: wave 015 of the [roadmap](../roadmap.md)

## Purpose

Someone fades the pixels of a layer and keeps its shadow, glow, outline and color overlay, for example to show
only the outline of a text.

## Rules

- `fill` belongs to pixel layers and is 1 by default. The setting appears once a layer has effects.
- Effects stay out of the area that the layer's own pixels hide, however far these have faded.
- **Changed for existing files**: this also holds when the whole layer is see-through. Before, its shadow and
  outline showed through the layer itself.
- PSD files keep the value. Where there is a color overlay, it is part of the written pixels instead.

## Requirements

- **FR-001**: Moving `fill` MUST NOT change the look in jumps, also along soft edges.
- **FR-002**: Screen, export and PSD files MUST agree within the tolerance in feature 001.

## Constitution check

All principles hold. Stored pixels stay as they are; `behindShare` in `engine/src/style.zig` and the tile shader
hold the same rule; the tests were written first.
