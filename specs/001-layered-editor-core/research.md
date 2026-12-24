# Research: Layered Editor Core

## Pixel storage
- **Decision**: Sparse 256 × 256 tiles, reference counted and copied on write. 8-bit straight alpha.
- **Rationale**: Empty areas cost nothing, and undo snapshots share unchanged tiles.
- **Alternatives considered**: Flat buffers (undo is too costly); inverse operations per command (each
  one is a chance for undo to be inexact).

## History
- **Decision**: Commands run on a snapshot, which becomes current only on success.
- **Rationale**: Undo is exact by construction, and a failed command cannot leave a half-made change.
- **Alternatives considered**: Per-command undo logic.

## Rendering
- **Decision**: WebGL2 composites visible tiles at view resolution, one pass per layer, using
  half-float targets where available. Textures are cached by tile generation number.
- **Rationale**: Cost follows screen size rather than document size.
- **Alternatives considered**: Compositing at document resolution; uploading CPU output each frame.

## GPU tolerance
- **Decision**: At 100% zoom, every blend mode and adjustment may differ from the engine by at most 1
  step of 255 over opaque pixels, and by at most 2 where layers are semi-transparent.
  Tables with jumps (threshold, posterize) turn a rounding difference into a visible one, so for these
  under 1% of the pixels may differ by more than 2 steps.
- **Rationale**: From 100% zoom up, textures hold the exact stored color. Zoomed-out views need
  premultiplied color to filter correctly, which loses precision where alpha is low; color dodge and
  burn were seen to drift by up to 10 steps there. Exports come from the engine and are not affected.
- **Alternatives considered**: Premultiplied textures at every zoom (the drift above also at 100%);
  half-float tile textures (twice the GPU memory).

## Exact pixels from browser decoders
- **Decision**: Decode with `createImageBitmap` without premultiplication, and read the pixels back
  through a WebGL framebuffer.
- **Rationale**: A 2D canvas premultiplies alpha, which changes semi-transparent colors.
- **Alternatives considered**: 2D canvas `getImageData`.

## Recovery
- **Decision**: Store each tile in IndexedDB under its generation number, plus a small manifest.
- **Rationale**: A tile with a given number never changes once history holds it, so each save writes
  only new tiles.
- **Alternatives considered**: Writing the whole document each time.

## Browser tests
- **Decision**: A small DevTools-protocol client over Bun's built-in WebSocket.
- **Rationale**: It needs no dependency and uses the installed Chrome.
- **Alternatives considered**: Playwright and Puppeteer. Firefox and Safari will need one of these
  or manual checks later.

## Long changes without blocking
- **Decision**: Filters, fills and the drawing of layer effects keep their position between calls. A
  command in steps works on its own copy and is recorded at the end. Running a command at once uses the
  same steps, so both ways give the same pixels. Other changes are refused until it is finished.
- **Rationale**: Undo, replay and failures stay as they were, because nobody sees an unfinished document.
- **Alternatives considered**: Queuing later changes (they would act on an image the person has not seen);
  a worker (see below).

## Export and save without blocking
- **Decision**: The engine cuts these jobs into steps on a snapshot, and the shell runs steps for 6 ms at
  a time between frames.
- **Rationale**: Snapshots share their tiles, so they are free. There is one copy of the document and no
  second engine to keep in step.
- **Alternatives considered**: A worker with its own engine (sends the whole document first, twice the
  memory); shared memory (needs special headers, which static hosts often cannot set).
