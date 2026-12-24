# Implementation Plan: Layered Editor Core

**Branch**: `001-layered-editor-core` | **Date**: 2026-12-24 | **Spec**: [spec.md](./spec.md)

## Summary

A Zig engine compiled to WebAssembly owns documents, pixels, history and file formats. A small
TypeScript shell draws the interface, forwards input as commands, and composites the engine's tiles
with WebGL2. The engine's CPU compositor produces every export and is the reference for GPU output.

## Technical Context

**Language/Version**: Zig 0.16.0 (engine, server); Svelte 5 and TypeScript, built with Bun 1.3.14 (shell)

**Primary Dependencies**: Svelte 5 (MIT), chosen by the project owner, for interface components. Its small
runtime is bundled, so nothing is loaded from elsewhere. Otherwise the Zig standard library and browser APIs.

**Storage**: Files chosen by the user; IndexedDB for recovery; Cache Storage for offline use

**Testing**: `zig build test` (native engine); `bun test` (shell units and browser tests, driving the
installed Chrome through the DevTools protocol)

**Target Platform**: Current and previous Chrome, Edge, Firefox and Safari, on desktop

**Project Type**: Web application with a WebAssembly engine and an optional static file server

**Performance Goals**: p95 frame time of 16.7 ms or less on a 4000 × 3000, 10-layer document

**Constraints**: Offline after first load; 5 MB compressed download; 4 GB WebAssembly address space

**Scale/Scope**: 25 requirements, one screen, documents up to 16384 px per side and 100 megapixels

## Constitution Check

| Principle | Status | How |
|-----------|--------|-----|
| I. Browser-only, local-first | Pass | No network calls after load; service worker caches the app |
| II. Zig engine, thin shell | Exception | Browser decodes PNG/JPEG/WebP and encodes JPEG/WebP; see below |
| III. WebGL with a reference | Pass | GPU and CPU output are compared for every blend mode and adjustment |
| IV. One command registry | Pass | Registry in `engine/src/commands.zig`; shell lists it |
| V. Non-destructive, fidelity | Pass | Masks and adjustments are layers' data; PSD import returns warnings |
| VI. Test-first | Pass | Test tasks precede implementation tasks in each story |
| VII. Original work | Pass | Own layout, icons and wording; formats from public specifications |

Re-checked after design: unchanged.

## Project Structure

### Documentation (this feature)

```text
specs/001-layered-editor-core/
├── plan.md, research.md, data-model.md, quickstart.md
├── contracts/engine-abi.md, contracts/native-format.md
└── tasks.md
```

### Source Code (repository root)

```text
build.zig            # engine wasm, native tests, server
engine/src/          # Zig engine
server/main.zig      # optional static file server
web/src/             # shell: input, WebGL, state; components/ holds the Svelte interface
web/public/          # HTML, styles, manifest
web/build.ts         # Bun bundling into dist/
tests/browser/       # end-to-end and GPU/CPU comparison tests
```

**Structure Decision**: One repository with the engine, server and shell as sibling directories. The
engine has no dependency on the other two.

## Complexity Tracking

| Violation | Why Needed | Simpler Alternative Rejected Because |
|-----------|------------|-------------------------------------|
| JPEG and WebP decoding and encoding, and PNG decoding, use the browser's codecs (Principle II) | FR-005 and FR-022 need them; browsers supply hardened decoders with color conversion and orientation | Writing JPEG and WebP codecs in Zig is a project of its own and adds an attack surface. The engine checks headers and size limits first, and writes PNG itself so that exports are exact |
