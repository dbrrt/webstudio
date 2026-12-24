# Tasks: Layered Editor Core

**Input**: Design documents from `specs/001-layered-editor-core/`

Tests are required by the constitution and come before the code they cover.

## Phase 1: Setup

- [x] T001 Create `build.zig`, `build.zig.zon`, `package.json`, `tsconfig.json`, `.gitignore`, version pins
- [x] T002 [P] Static file server in `server/main.zig`
- [x] T003 [P] Bundling, Svelte compilation and service worker generation in `web/build.ts`, `web/svelte-plugin.ts`
- [x] T004 [P] Chrome test driver in `tests/browser/chrome.ts`

## Phase 2: Foundation

- [x] T005 Tiles and planes, with sharing tests, in `engine/src/tile.zig`
- [x] T006 Document, nodes and history in `engine/src/document.zig`, `engine/src/session.zig`
- [x] T007 Blend functions with exact-value tests in `engine/src/blend.zig`
- [x] T008 CPU compositor in `engine/src/composite.zig`
- [x] T009 Command registry in `engine/src/commands.zig`
- [x] T010 ABI in `engine/src/abi.zig`; typed wrapper in `web/src/engine.ts`
- [x] T011 WebGL2 compositor in `web/src/renderer.ts`

## Phase 3: User Story 1 - Open, view and export (P1)

- [x] T012 [US1] Tests: header probing, PNG output, open/zoom/export, offline
- [x] T013 [P] [US1] Header probing in `engine/src/probe.zig`; PNG writer in `engine/src/png.zig`
- [x] T014 [US1] Svelte interface, file input, view control, export dialog in `web/src/`
- [x] T015 [US1] Crop, image size and canvas size in `engine/src/transform.zig`

## Phase 4: User Story 2 - Layers (P2)

- [x] T016 [US2] Tests: ordering, grouping, exact undo, GPU/CPU comparison for all blend modes
- [x] T017 [US2] Layer commands and transforms
- [x] T018 [US2] Layer panel in `web/src/components/Layers.svelte`

## Phase 5: User Story 3 - Paint (P3)

- [x] T019 [US3] Tests: stroke continuity, opacity limit, replay, one undo per stroke
- [x] T020 [US3] Brush, eraser, fill and color picking in `engine/src/paint.zig`
- [x] T021 [US3] Brush input with pen pressure in `web/src/tools.ts`

## Phase 6: User Story 4 - Select and mask (P4)

- [x] T022 [US4] Tests: shapes, combining, feathering, painting limits, mask reversibility
- [x] T023 [US4] Selections in `engine/src/select.zig`; mask commands
- [x] T024 [US4] Selection tools and outline

## Phase 7: User Story 5 - Adjust (P5)

- [x] T025 [US5] Tests: exact tables, stored pixels unchanged, GPU/CPU comparison
- [x] T026 [US5] Adjustments in `engine/src/adjust.zig`, both compositors and the panel

## Phase 8: User Story 6 - Keep work (P6)

- [x] T027 [US6] Tests: round trip, corrupted and truncated files, PSD import, recovery
- [x] T028 [US6] Native format in `engine/src/format.zig`
- [x] T029 [US6] PSD reader in `engine/src/psd.zig`
- [x] T030 [US6] Recovery in `web/src/recovery.ts`

## Phase 9: Polish

- [ ] T031 Accessibility review against WCAG 2.2 AA: automated checks pass; what is left is in [accessibility.md](./accessibility.md)
- [x] T032 Meet the frame budget for zooming and panning; see [performance.md](./performance.md)
- [x] T035 Keep the interface responsive during export and saving
- [ ] T037 Run filters and large fills in steps too; they block for up to 5 seconds on 12 megapixels
- [ ] T036 Open real PSD files from several programs (only constructed files have been tested)
- [ ] T033 Checks in Firefox, Safari and Edge
- [ ] T034 Usability trial for SC-006

**Order**: Phases 1 and 2 block the rest. Stories then follow priority order.
