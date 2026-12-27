---
title: WebStudio
description: A suite of picture, drawing, and audio apps that run in the browser.
icon: layout-grid
---

WebStudio is a suite of browser apps. PhotoFool edits pictures in layers. VectorFool draws shapes and paths. SoundFool records, edits, and mixes audio. FilmFool cuts a sequence. FigFool lays out screens. TextureFool paints a mesh. Each product has its own page, its own icon, and its own address. Opening, editing, saving, and exporting run on this device. The suite needs no account and no install.

![The WebStudio home page, with a tile for each product](/home.png)

<Columns cols={2}>
  <Card title="PhotoFool" icon="image" href="/photofool/">
    Layers, masks, adjustments, filters, paint, and export.
  </Card>
  <Card title="VectorFool" icon="pen-tool" href="/vectorfool/">
    Pen, shapes, type, and SVG.
  </Card>
  <Card title="SoundFool" icon="audio-lines" href="/soundfool/">
    Tracks, clips, notes, mix, and a WAV bounce.
  </Card>
  <Card title="FilmFool" icon="clapperboard" href="/filmfool/">
    Bins, a sequence, cuts, and a saved project.
  </Card>
  <Card title="FigFool" icon="layout" href="/figfool/">
    Frames, layout, components, and a saved file.
  </Card>
  <Card title="TextureFool" icon="box" href="/texturefool/">
    A mesh, paint, bake, and a saved project.
  </Card>
  <Card title="Getting started" icon="play" href="/start">
    Open the suite, pick a product, and keep the work.
  </Card>
  <Card title="How it is built" icon="cpu" href="/process/">
    The Zig engine, the Svelte shell, recordings, and the optional server.
  </Card>
  <Card title="Open the suite" icon="app-window" href="https://dbrrt.github.io/webstudio/">
    The home page lists every product.
  </Card>
</Columns>

## Products

| Product | Address | What it is for |
| --- | --- | --- |
| PhotoFool | [`/layers/`](https://dbrrt.github.io/webstudio/layers/) | Pictures, layers, paint, selections, adjustments, and filters |
| VectorFool | [`/paths/`](https://dbrrt.github.io/webstudio/paths/) | Shapes, paths, type, and SVG |
| SoundFool | [`/sound/`](https://dbrrt.github.io/webstudio/sound/) | Audio and instrument tracks, mix, record, and bounce |
| FilmFool | [`/film/`](https://dbrrt.github.io/webstudio/film/) | Bins, sequences, cuts, and export |
| FigFool | [`/fig/`](https://dbrrt.github.io/webstudio/fig/) | Frames, layout, components, and prototypes |
| TextureFool | [`/texture/`](https://dbrrt.github.io/webstudio/texture/) | Mesh paint, bake, and texture export |

The WebStudio control in the top bar lists every product and the documentation. On PhotoFool and VectorFool that control shows the current tool. On SoundFool it shows SoundFool.

![The product menu, listing every WebStudio app and the documentation](/photofool/switch.png)

## PhotoFool

![PhotoFool with a dusk poster, histogram, and layers](/photofool/preview.png)

PhotoFool is the picture editor. A document is a stack of layers. Paint, crop, selections, adjustments, filters, text, masks, and layer styles stay on those layers until you flatten or export a picture file.

- Opens PNG, JPEG, WebP, AVIF, GIF, TIFF, PSD, PSB, and WebStudio files. A `.cube` file is a colour lookup table.
- Saves a `.webstudio` file that keeps the layers, and exports PNG, JPEG, WebP, AVIF, GIF, TIFF, or PSD.
- Paints, clones, heals, lightens, darkens, blurs, sharpens, smudges, and fills on pixels, a mask, a filter mask, or the selection.
- Selects by box, oval, lasso, polygon, magnetic edge, quick paint, similar colour, hue, lightness, or subject.
- Keeps Levels, Curves, Hue and saturation, and the other adjustments as layers you can change later.
- Runs blur, noise, stylize, distort, and sharpen filters with a live preview, and can keep a filter editable.
- Records a sequence of steps and plays it on many files from the command line.

[PhotoFool overview](/photofool/) · [Getting started](/photofool/start) · [File formats](/photofool/files) · [Open PhotoFool](https://dbrrt.github.io/webstudio/layers/)

## VectorFool

![VectorFool with a harbor mark and a selected path](/vectorfool/preview.png)

VectorFool is the drawing app. Shapes, paths, and type stay editable. A new page opens on a 1600 × 1200 artboard.

- Opens SVG first, then the same picture and WebStudio kinds PhotoFool opens, except `.cube`.
- Draws with Selection, Direct Selection, Pen, Rectangle, Ellipse, Polygon, Star, Line, Type, and Hand.
- Joins shapes, cuts one out of another, keeps the overlap, or keeps where they do not overlap.
- Sets type on the artboard or along a path, then can turn letters into shapes.
- Saves a `.webstudio` file, or exports SVG or PNG.

Paint, crop, filters, the brush panel, and the histogram belong to PhotoFool. A WebStudio file can still move from one product to the other.

[VectorFool overview](/vectorfool/) · [Getting started](/vectorfool/start) · [Open VectorFool](https://dbrrt.github.io/webstudio/paths/)

## SoundFool

![SoundFool Arrange with the demo song on four tracks](/soundfool/preview.png)

SoundFool is the audio app. A session holds tracks, clips, notes, and WAV sources. Playback, mixing, recording, and bounce stay in the page.

- Opens the demo song, imports a WAV, or records a take from the microphone.
- Arranges audio and instrument tracks, then moves, splits, or deletes clips.
- Adds and removes notes on the note roll of an instrument track.
- Mixes with volume, balance, mute, solo, arm, and the Gain, Tone, Squeeze, Echo, and Room inserts.
- Saves a `.soundfool` session and bounces the mix to WAV.

SoundFool imports WAV. It does not open MP3, AIFF, FLAC, or MIDI files. The current page can save a session; it does not list Open session.

[SoundFool overview](/soundfool/) · [Getting started](/soundfool/start) · [Open SoundFool](https://dbrrt.github.io/webstudio/sound/)

## FilmFool

![FilmFool with bins, a dusk sequence, and clips on the timeline](/filmfool/editor.png)

FilmFool is the video app. A project holds bins, a sequence, and clips. Import a still, a video, or a WAV, place clips, and save a `.filmfool` file.

[FilmFool overview](/filmfool/) · [Getting started](/filmfool/start) · [Open FilmFool](https://dbrrt.github.io/webstudio/film/)

## FigFool

![FigFool with a phone screen, a tablet board, and the Layers panel](/figfool/editor.png)

FigFool is the interface design app. A file holds frames, shapes, and text. Draw a frame, line children up, and save a `.figfool` file.

[FigFool overview](/figfool/) · [Getting started](/figfool/start) · [Open FigFool](https://dbrrt.github.io/webstudio/fig/)

## TextureFool

![TextureFool with a painted texture and two layers](/texturefool/paint.png)

TextureFool is the 3D texture app. A cube project is already open. Paint the texture, bake maps, and save a `.texturefool` file.

[TextureFool overview](/texturefool/) · [Getting started](/texturefool/start) · [Open TextureFool](https://dbrrt.github.io/webstudio/texture/)

## What you need

- A current or previous major version of Chrome, Edge, Firefox, or Safari.
- WebAssembly, and for PhotoFool and VectorFool also WebGL2, OffscreenCanvas, image decoding, and dialogs.
- A microphone only when you record a SoundFool take. The browser asks for permission.

After the first load, the suite can work offline. Image and audio data leave the device only when you start an action that writes a file.

## Guides

- [Getting started](/start): open a product, make a first edit, and keep the work.
- [PhotoFool](/photofool/): files, menus, tools, layers, adjustments, filters, shortcuts, export, and recordings.
- [VectorFool](/vectorfool/): files, menus, tools, paths, shapes, type, objects, and export.
- [SoundFool](/soundfool/): menus, session, Arrange, notes, Mix, record, and bounce.
- [How WebStudio is built](/process/): toolchain, products, recordings, tests, and the optional server.
