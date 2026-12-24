<!--
Sync Impact Report (remove before committing)
- Version change: template → 1.0.0 (initial ratification)
- Principles added: I. Browser-Only and Local-First; II. Zig Engine, Thin Shell;
  III. WebGL Rendering Checked Against a Reference; IV. One Command Registry;
  V. Non-Destructive Editing and File Fidelity; VI. Test-First (NON-NEGOTIABLE);
  VII. Original Work and Clean Provenance
- Sections added: Technical Constraints and Budgets; Development Workflow and Quality Gates
- Sections removed: none
- Deferred TODOs: none
-->
# WebStudio Constitution

WebStudio is an original layered image editor that runs entirely in the browser.

## Core Principles

### I. Browser-Only and Local-First

- Every editing feature MUST work in a supported browser with no installation, extension, native
  helper or account.
- Opening, editing, saving and exporting MUST work offline after the first load.
- Image data MUST NOT leave the device unless the user starts an action that says it will.
- No editing feature may depend on a server being reachable.

**Rationale**: Zero installation is the reason the product exists, and people will only open private
images in a web page if those images stay on their machine.

### II. Zig Engine, Thin Shell

- The document model, compositing, filters, selections, history and file codecs MUST be written in
  Zig and compiled to WebAssembly.
- Any server component MUST also be written in Zig, and MUST be optional to editing.
- The engine MUST build and pass its tests natively, without a browser or DOM.
- The browser shell MUST be limited to UI, input, WebGL calls and browser APIs. It MUST NOT hold
  authoritative document state or implement pixel algorithms outside shaders.
- The engine/shell boundary MUST be a documented, versioned interface.

**Rationale**: One portable engine can be tested quickly and reused by a command-line tool or server.

### III. WebGL Rendering Checked Against a Reference

- Interactive rendering MUST use WebGL2. Other graphics APIs MAY be added but MUST NOT be required.
- The engine MUST include a CPU compositor, which defines the correct result.
- Every blend mode, adjustment and filter with a GPU path MUST be compared with the CPU result in
  automated tests, within a tolerance written down for that operation.
- Loss of the WebGL context MUST NOT lose document data.

**Rationale**: GPU output varies between drivers, so a deterministic reference makes errors visible.

### IV. One Command Registry

- Every state-changing action MUST be a named command with typed parameters in one registry.
- Menus, shortcuts, tools and scripts MUST call that registry and MUST NOT bypass it.
- Every document-changing command MUST be undoable and MUST be replayable with the same result.

**Rationale**: A single path gives undo, automation and testability without separate implementations.

### V. Non-Destructive Editing and File Fidelity

- Where an edit can be kept re-editable, that MUST be the default behaviour.
- A document saved in the native format and reopened MUST be equivalent in structure and pixels.
- When a format cannot represent something, the user MUST be told before the loss happens.
- File parsers MUST treat input as untrusted: malformed files MUST fail with an error, never a crash
  or unbounded allocation.

**Rationale**: Losing someone's work, or silently flattening it, is the worst failure an editor has.

### VI. Test-First (NON-NEGOTIABLE)

- Tests MUST be written before the implementation and MUST be seen to fail first.
- Pixel operations MUST have golden-image or exact-value tests.
- Codecs MUST have round-trip tests and malformed-input tests.
- Each user story MUST have at least one end-to-end test in a real browser.

**Rationale**: Image bugs are easy to introduce and hard to notice by eye.

### VII. Original Work and Clean Provenance

- The name, visual design, icons, interface text, sample images and documentation MUST be original
  or used under a recorded licence.
- Other editors MAY inform which capabilities to offer. Their branding, artwork, wording and
  distinctive visual design MUST NOT be copied.
- File formats MUST be implemented from public specifications or observed file behaviour.
- Adapting third-party code requires a compatible licence, retained notices and an entry in
  `THIRD_PARTY.md` made in the same change.

**Rationale**: Common image-editing capabilities are open to everyone; other people's expression is
not. Recording provenance as work happens is far cheaper than reconstructing it.

## Technical Constraints and Budgets

- **Toolchain**: The Zig and Bun versions MUST be pinned in the repository. The baselines are Zig
  0.16.0 and Bun 1.3.14.
- **Browser shell tooling**: Bun MUST be used for package management, scripts, bundling and shell unit
  tests. npm, pnpm and yarn MUST NOT be used, and `bun.lock` MUST be the only JavaScript lockfile.
  Bun is a development tool only: it MUST NOT be needed to run WebStudio, and any server component
  stays in Zig (Principle II).
- **Browsers**: The current and previous major versions of Chrome, Edge, Firefox and Safari.
- **Interaction**: Painting, panning and zooming MUST keep a 95th-percentile frame time of 16.7 ms or
  less on a 4000 × 3000, 10-layer document on the project's recorded reference machine.
- **Initial download**: The compressed application MUST be 5 MB or less, excluding optional assets.
- **Memory**: Pixel storage MUST be tiled. Exceeding a memory limit MUST produce a recoverable error.
- **Dependencies**: Each new runtime dependency MUST be justified in the feature's plan.
- **Accessibility**: Controls outside the canvas MUST be keyboard operable and meet WCAG 2.2 AA.

## Development Workflow and Quality Gates

- Work follows the Spec Kit order: specify, clarify, plan, tasks, analyze, implement.
- Each feature specification MUST be a slice that can be delivered and tested independently.
- Each plan MUST include a check against every principle above. A violation MUST be justified in the
  plan's complexity section or removed.
- A change MUST NOT merge unless native engine tests, GPU/CPU comparison tests, browser tests and
  budget checks pass for the areas it touches.

## Governance

- This constitution takes precedence over other project practices.
- Amendments MUST be made by a reviewed change to this file that states the reason and any migration
  needed for existing specifications or code.
- Versioning is semantic: MAJOR for removing or redefining a principle, MINOR for adding or
  materially expanding one, PATCH for clarifications.
- Every review MUST check compliance with these principles.

**Version**: 1.0.0 | **Ratified**: 2026-12-24 | **Last Amended**: 2026-12-24
