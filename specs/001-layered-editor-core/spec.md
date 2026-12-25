# Feature Specification: Layered Editor Core

**Feature Branch**: `001-layered-editor-core`

**Created**: 2026-12-24

**Status**: Draft

**Input**: User description: "The goal of WebStudio is to offer what PhotoCraft (https://getartcraft.com/apps/photocraft) offers, operating fully in the browser with WebGL and no installation, with the backend rewritten in Zig."

This is the first slice of that goal: a usable layered editor on which later features build. WebStudio
is an original product with its own name, design and wording; PhotoCraft is a reference for the range
of capabilities only. Technology decisions are recorded in the project constitution.

## User Scenarios & Testing *(mandatory)*

### User Story 1 - Open, view and export an image (Priority: P1)

A person visits WebStudio, opens an image from their device, inspects it by zooming and panning, and
exports a copy in the format they need. They install nothing and create no account.

**Why this priority**: It proves the central promise and every other story depends on it.

**Independent Test**: Open a photo in a fresh browser profile, zoom to 100%, export it as PNG, and
compare the pixels with the original.

**Acceptance Scenarios**:

1. **Given** a first-time visitor, **When** they drop a PNG, JPEG or WebP on the page, **Then** it
   opens as a document with one layer at its original pixel dimensions.
2. **Given** an open document, **When** they zoom and pan, **Then** the point under the pointer stays
   fixed while zooming and the canvas follows the pointer while panning.
3. **Given** an open document, **When** they export to PNG at full size, **Then** the file's pixels
   match the composited document.
4. **Given** the app has loaded once, **When** the network is disconnected, **Then** opening, editing
   and exporting still work.

---

### User Story 2 - Compose with layers (Priority: P2)

A person combines several images in one document, arranging, grouping, hiding and blending layers.

**Why this priority**: Layers separate an editor from a viewer and underpin masks and adjustments.

**Independent Test**: Build a three-layer composition using opacity and a blend mode, and compare the
export with a stored expected image.

**Acceptance Scenarios**:

1. **Given** an open document, **When** they add a second image, **Then** it becomes a new layer above
   the active one.
2. **Given** several layers, **When** they reorder, hide, rename, duplicate, group or delete one,
   **Then** the canvas and layer list both show the change.
3. **Given** a selected layer, **When** they change its opacity or blend mode, **Then** the canvas
   previews the result while the control is moving.
4. **Given** any sequence of changes, **When** they undo every step and redo them all, **Then** the
   document returns to exactly the same state.

---

### User Story 3 - Paint and erase (Priority: P3)

A person paints on a layer with a brush of chosen size, hardness, opacity and color, and erases.

**Why this priority**: Painting is the basic creative act, and mask editing uses the same tools.

**Independent Test**: Paint a stroke, erase part of it, undo twice, and confirm that the layer is
unchanged.

**Acceptance Scenarios**:

1. **Given** an active layer, **When** they drag with the brush, **Then** a continuous stroke appears
   under the pointer without gaps, even in fast movements.
2. **Given** a pressure-sensitive pen, **When** they vary the pressure, **Then** the stroke varies in
   size or opacity according to their setting.
3. **Given** a completed stroke, **When** they undo once, **Then** that whole stroke is removed.

---

### User Story 4 - Select and mask (Priority: P4)

A person limits edits to part of the image, then turns a selection into a mask that hides part of a
layer without deleting pixels.

**Why this priority**: Local, reversible edits are required for real retouching and compositing.

**Independent Test**: Select a region, create a mask from it, then disable the mask and confirm that
the original pixels are intact.

**Acceptance Scenarios**:

1. **Given** an open document, **When** they draw a rectangular, elliptical or freehand selection,
   **Then** its boundary is shown and painting affects only the selected area.
2. **Given** a selection, **When** they add to, subtract from, invert or feather it, **Then** the
   selection updates accordingly.
3. **Given** a selection, **When** they create a layer mask, **Then** pixels outside it are hidden but
   retained.

---

### User Story 5 - Adjust color without damage (Priority: P5)

A person corrects tone and color with adjustment layers that can be changed or removed at any time.

**Why this priority**: It is the most common photo-editing need and builds on layers and masks.

**Independent Test**: Add a levels adjustment, save, reopen, change its values, remove it, and confirm
that the original pixels return.

**Acceptance Scenarios**:

1. **Given** a photo, **When** they add a levels, curves, hue/saturation or brightness/contrast
   adjustment, **Then** the layers below it change on the canvas and their stored pixels do not.
2. **Given** an adjustment layer, **When** they mask it, **Then** it affects only the visible area.

---

### User Story 6 - Keep and resume work (Priority: P6)

A person saves a document with everything still editable, and gets unsaved work back after a crash.

**Why this priority**: The editor is not dependable for longer work until documents can be kept.

**Independent Test**: Save a document that uses every feature in this specification, reopen it in
another supported browser, and compare structure and pixels.

**Acceptance Scenarios**:

1. **Given** a document with groups, masks and adjustments, **When** they save and reopen it, **Then**
   all of them are present and editable.
2. **Given** unsaved changes, **When** the tab closes unexpectedly and they return, **Then** they are
   offered the recovered document.
3. **Given** a layered PSD file, **When** they open it, **Then** supported layers are editable and
   anything unsupported is listed.

### Edge Cases

- A file is damaged, truncated, or does not match its extension: show an error naming the problem and
  leave other open documents unaffected.
- An image is too large for the available memory: refuse before editing starts and state the limit.
- The graphics system resets during editing: restore the view with no loss of document data.
- Browser storage is full or blocked: warn that recovery is unavailable and keep saving to file.
- Exporting transparency to JPEG: say that transparency will be filled, and with which color.
- The browser lacks a required capability: name what is missing instead of showing a blank page.
- A photo carries an orientation tag or a non-sRGB color profile: display it upright and convert its
  colors for display.
- Painting is attempted on a hidden or locked layer, or a group: explain why nothing was painted.

## Requirements *(mandatory)*

### Functional Requirements

**Access and privacy**

- **FR-001**: Users MUST be able to use every function here without installing software or signing in.
- **FR-002**: The system MUST NOT transmit image content or file names off the device.
- **FR-003**: All functions MUST remain available offline after the first successful load.

**Documents and viewing**

- **FR-004**: Users MUST be able to create a blank document with a chosen size and background.
- **FR-005**: Users MUST be able to open PNG, JPEG and WebP files by file picker, drag and drop, or
  clipboard paste.
- **FR-006**: Users MUST be able to have several documents open and switch between them.
- **FR-007**: Users MUST be able to zoom from 5% to 3200%, pan, and fit the document to the window.
- **FR-008**: Users MUST be able to crop a document and change its image size and canvas size.

**Layers**

- **FR-009**: Users MUST be able to add, delete, duplicate, rename, reorder, group, hide and lock layers.
- **FR-010**: Users MUST be able to set each layer's opacity and one of at least these blend modes:
  normal, multiply, screen, overlay, darken, lighten, color dodge, color burn, hard light, soft light,
  difference, exclusion, hue, saturation, color and luminosity.
- **FR-011**: Users MUST be able to move, scale, rotate and flip a layer's content.

**Painting, selections and masks**

- **FR-012**: Users MUST be able to paint and erase with adjustable size, hardness, opacity and color.
- **FR-013**: Brush size and opacity MUST be able to respond to pen pressure where it is available.
- **FR-014**: Users MUST be able to pick a color from the canvas and fill an area with a color.
- **FR-015**: Users MUST be able to make rectangular, elliptical, freehand and similar-color selections.
- **FR-016**: Users MUST be able to add to, subtract from, intersect, invert, feather and clear a
  selection.
- **FR-017**: Users MUST be able to create a layer mask, paint on it, disable it and delete it.

**Adjustments**

- **FR-018**: Users MUST be able to add levels, curves, hue/saturation and brightness/contrast as
  adjustment layers, and edit their values later.

**History and commands**

- **FR-019**: Users MUST be able to undo and redo at least the last 100 document changes, subject to a
  stated memory limit.
- **FR-020**: Every action MUST be reachable from a searchable command list, and common actions MUST
  have keyboard shortcuts.

**Saving and exporting**

- **FR-021**: Users MUST be able to save to and reopen a native document format that preserves
  everything in this specification.
- **FR-022**: Users MUST be able to export PNG, JPEG and WebP with quality and scale options, and see
  the resulting file size before saving.
- **FR-023**: Users MUST be able to open 8-bit RGB layered PSD files, keeping pixel layers, groups,
  layer masks, opacity and supported blend modes.
- **FR-024**: The system MUST list any content it cannot preserve when opening or exporting a file.
- **FR-025**: The system MUST keep a local recovery copy of unsaved work and let users delete it.

### Key Entities

- **Document**: An image being edited; has dimensions, resolution, color profile and a layer tree.
- **Layer**: An item in the tree; has a name, visibility, lock, opacity, blend mode and optional mask.
  It is a pixel layer, group or adjustment layer.
- **Mask**: Per-pixel visibility attached to a layer, which can be enabled or disabled.
- **Selection**: The document area, with soft edges, that edits currently apply to.
- **Command**: A named, repeatable action with parameters.
- **History**: The ordered document changes that can be undone and redone.
- **Recovery Copy**: A locally stored snapshot of unsaved work.

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-001**: A first-time visitor on a 50 Mbit/s connection can go from opening the site to viewing
  their own 12-megapixel photo in under 15 seconds.
- **SC-002**: On a 4000 × 3000, 10-layer document, painting, panning and zooming show at least 60
  updates per second for 95% of the interaction time on the reference machine.
- **SC-003**: 100% of the test documents reopen from the native format with identical structure and
  pixels.
- **SC-004**: No image content or file name appears in network traffic during a full test session.
- **SC-005**: After a forced tab closure, recovered work is no more than 30 seconds old in at least 95%
  of trials.
- **SC-006**: At least 8 of 10 people who have used a layered editor before can open a photo, add a
  masked adjustment and export the result within 5 minutes without help.
- **SC-007**: Every damaged file in the test collection produces an error message, and none closes or
  freezes the editor.

## Assumptions

- PhotoCraft's published material describes no server: it is a desktop application with a Rust engine.
  "Backend" is therefore taken to mean the editing engine. No server is needed for this feature beyond
  one that delivers the application files.
- WebStudio is a new implementation, not a port. PhotoCraft's source is offered under MIT or Apache-2.0,
  so adapting parts of it is possible, but only under the constitution's provenance rules.
- Documents in this slice are 8 bits per channel, edited in sRGB.
- Desktop browsers with a mouse, trackpad or pen come first. Phone layouts are out of scope.
- The interface is in English first, with text kept ready for translation.
- Features 004 to 010 add filters, shapes, text, retouching, layer styles, PSD writing, clipping, merging,
  and recordings that can be played on many files. The following
  belong to later specifications: vector paths; smart objects; subject selection; 16- and 32-bit, CMYK
  and Lab documents; soft proofing; PSB and other layered formats; command-line and agent control.
- Accounts, cloud storage, live collaboration and generative image features are not part of the goal.
