<h1 align="center">WebStudio</h1>

<p align="center">
<b>Picture, drawing, and audio apps that run in the browser. Files stay on this device.</b>
</p>

<p align="center">
  <a href="https://dbrrt.github.io/webstudio/">Open the suite</a>
  ·
  <a href="https://dbrrt.github.io/webstudio/docs/">Docs</a>
  ·
  <a href="photofool/">PhotoFool</a>
  ·
  <a href="vectorfool/">VectorFool</a>
  ·
  <a href="soundfool/">SoundFool</a>
  ·
  <a href="filmfool/">FilmFool</a>
  ·
  <a href="figfool/">FigFool</a>
  ·
  <a href="texturefool/">TextureFool</a>
</p>

The home page opens **PhotoFool**, **VectorFool**, **SoundFool**, **FilmFool**, **FigFool**, and **TextureFool**. The WebStudio menu lists every product. Nothing to install, and no account.

## PhotoFool

Edit pictures in layers: paint, select, adjust, filter, and export.

![PhotoFool with a dusk poster, histogram, and layers](photofool/preview.png)

[PhotoFool README](photofool/) · [PhotoFool docs](https://dbrrt.github.io/webstudio/docs/photofool/) · [Open PhotoFool](https://dbrrt.github.io/webstudio/layers/)

## VectorFool

Draw shapes and paths. Text stays editable. Export SVG.

![VectorFool with a harbor mark and a selected path](vectorfool/preview.png)

[VectorFool README](vectorfool/) · [VectorFool docs](https://dbrrt.github.io/webstudio/docs/vectorfool/) · [Open VectorFool](https://dbrrt.github.io/webstudio/paths/)

## SoundFool

Arrange tracks, mix them, and bounce a WAV.

![SoundFool Arrange with the demo song on four tracks](soundfool/preview.png)

[SoundFool README](soundfool/) · [SoundFool docs](https://dbrrt.github.io/webstudio/docs/soundfool/) · [Open SoundFool](https://dbrrt.github.io/webstudio/sound/)

## FilmFool

Cut a sequence from stills, video, and sound.

[FilmFool README](filmfool/) · [FilmFool docs](https://dbrrt.github.io/webstudio/docs/filmfool/) · [Open FilmFool](https://dbrrt.github.io/webstudio/film/)

## FigFool

Lay out screens, frames, and components.

[FigFool README](figfool/) · [FigFool docs](https://dbrrt.github.io/webstudio/docs/figfool/) · [Open FigFool](https://dbrrt.github.io/webstudio/fig/)

## TextureFool

Paint a mesh and save the texture.

[TextureFool README](texturefool/) · [TextureFool docs](https://dbrrt.github.io/webstudio/docs/texturefool/) · [Open TextureFool](https://dbrrt.github.io/webstudio/texture/)

## Run it

Needs [Zig](https://ziglang.org) 0.16.0, [Bun](https://bun.sh) 1.3.14, and [moon](https://moonrepo.dev) 2.6 or newer.

```sh
just preview     # builds, then opens http://127.0.0.1:8080
```

Without [just](https://just.systems): `bun install`, `bun run build`, `bun run start`.

`dist/` can be served by any static file host. The home page is `/`, PhotoFool is `/layers/`, VectorFool is `/paths/`, SoundFool is `/sound/`, FilmFool is `/film/`, FigFool is `/fig/`, TextureFool is `/texture/`, and the docs are `/docs/`. Building the docs needs [OpenMint](https://dbrrt.github.io/openmint/).

## Docs

The [documentation](https://dbrrt.github.io/webstudio/docs/) covers every product feature. Build notes, recordings, and the optional server are on [How WebStudio is built](https://dbrrt.github.io/webstudio/docs/process/).

## Test it

```sh
bun run test
```
