# Feature Specification: Pass-through Groups

**Created**: 2026-12-25 | **Status**: Implemented | **Input**: wave 014 of the [roadmap](../roadmap.md)

## Purpose

Someone sorts layers into groups without changing how the image looks. Adjustments and blend modes inside
such a group act on the layers below it.

## Rules

- A group either passes through or has a blend mode. Choosing one ends the other.
- The opacity and mask of a pass-through group set how much of its whole change is kept.
- Grouping a layer makes a pass-through group. An empty group that is added has the Normal mode, as before.
- Where a group is clipped, or others are clipped to it, it is drawn as an image of its own, because its shape
  is needed.
- Merging a pass-through group joins its contents on their own. If they act on layers below, the look changes.

## Requirements

- **FR-001**: Screen and export MUST agree within the tolerance in feature 001, also with masks and nesting.
- **FR-002**: Native and PSD files MUST keep the setting, in both directions.

## Constitution check

All principles hold. No pixels change, both compositors follow the same rule, `layer.set` carries the setting,
and the tests in `engine/src/tests.zig` and `tests/browser/combine.test.ts` were written first.
