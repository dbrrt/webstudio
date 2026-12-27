# WebStudio

A suite of creative apps that run entirely in the browser. Nothing to install, no account, and files
stay on your device. The home page opens **PhotoFool**, a layered image editor, **VectorFool**, a
vector drawing app, and **SoundFool**, an audio editor. The WebStudio menu lists every product. Documentation is at
[dbrrt.github.io/webstudio/docs](https://dbrrt.github.io/webstudio/docs/). The engine is written in
Zig and compiled to WebAssembly, layers are drawn with WebGL2, and the interface is built with
Svelte 5. The interface talks to the engine in the page, so the suite is at
[dbrrt.github.io/webstudio](https://dbrrt.github.io/webstudio/).

![A poster with mountains, a sun and a title, next to the histogram and the list of its layers](docs/editor.png)

Open a section to see more:

<details>
<summary>Adjustments as layers</summary>

Adjustments, such as this curve, are layers of their own and can be changed at any time.

![A curves adjustment that adds contrast to the poster](docs/curves.png)

</details>

<details>
<summary>Shapes and paths</summary>

In VectorFool, shapes and text stay editable. Here the pen moves the points of a mountain ridge.

![The pen tool with the points and handles of a path, and its settings in the panel](docs/path.png)

</details>

<details>
<summary>Layer styles</summary>

Shadows, glows, outlines, bevels and overlays follow the layer when it changes.

![The title with a shadow, an outline and a bevel, and their settings in the panel](docs/style.png)

</details>

<details>
<summary>Filters with a live preview</summary>

Filters show their result while you change the settings, and stay editable afterwards.

![The halftone filter on the poster, with its form open](docs/filter.png)

</details>

<details>
<summary>Selections, colors and history</summary>

Select by shape, by color or by edge. The history goes back to any earlier state.

![A round selection around the sun, next to the navigator, history and color panels](docs/select.png)

</details>

<details>
<summary>Text on a path</summary>

In VectorFool, text can follow any shape, and both stay editable.

![Text that runs around the sun on a circle, with its settings in the panel](docs/text.png)

</details>

<details>
<summary>Combined shapes</summary>

In VectorFool, join shapes, cut one out of another, or keep only where they overlap.

![A badge made of two circles and a star](docs/combine.png)

</details>

<details>
<summary>Bending</summary>

Bend a layer of pixels into an arc, a wave and other forms, and see the result at once.

![The title bent into an arc, with the form open](docs/bend.png)

</details>

<details>
<summary>Scaling, turning and distorting</summary>

Handles on the image scale, turn, distort and bend a layer.

![The title with handles around it](docs/transform.png)

</details>

<details>
<summary>Masks</summary>

A mask hides parts of a layer without deleting them.

![The poster fading out to the right through a mask](docs/mask.png)

</details>

<details>
<summary>Mirrored painting</summary>

Strokes repeat across an axis or around the middle.

![A pattern of twelve repeated strokes in four colors](docs/mirror.png)

</details>

<details>
<summary>Slices</summary>

Cut the image into parts, and export them together.

![The poster cut into three named slices](docs/slices.png)

</details>

<details>
<summary>Rulers, guides and grid</summary>

Layers snap to guides, the grid and the edges of other layers.

![The poster with rulers, a grid and three guides](docs/guides.png)

</details>

<details>
<summary>Export</summary>

Save the whole image, each layer, each slice or a sheet, and keep the settings as a preset.

![The export form with format, scale and file size](docs/export.png)

</details>

<details>
<summary>Find any action</summary>

Ctrl+K finds every action by its name and shows its keys.

![A search for “sel” that lists the actions for selections](docs/find.png)

</details>

<details>
<summary>Light look</summary>

The editor follows the system, or stays dark or light.

![The editor with light panels](docs/light.png)

</details>

<details>
<summary>German</summary>

The language follows the browser, or is chosen in the View menu.

![The editor in German with the layer menu open](docs/german.png)

</details>

## Run it

Needs [Zig](https://ziglang.org) 0.16.0, [Bun](https://bun.sh) 1.3.14 and [moon](https://moonrepo.dev) 2.6 or newer.

```sh
just preview     # builds, then opens http://127.0.0.1:8080
```

Without [just](https://just.systems): `bun install`, `bun run build`, `bun run start`.

`dist/` can be served by any static file host. The included server is optional. The home page is `/`, PhotoFool is `/layers/`, VectorFool is `/paths/`, SoundFool is `/sound/`, and the docs are `/docs/`. Building the docs needs [OpenMint](https://dbrrt.github.io/openmint/).

## Edit many files at once

Record the steps in the editor (File menu, Recordings), and save the recording as a file. Then play it on any
number of images without a browser. The results have the same pixels as in the editor:

```sh
bun web/cli.ts look.json --as jpeg --to small photos/*.jpg     # --help lists the options
```

## Call the engine from a program

The server, built on [Bolt](https://github.com/dbrrt/bolt), also offers the engine as a gRPC service
over HTTP/2, and over HTTP/3 (QUIC) when it has a certificate. It accepts local connections only. The
editor in the browser does not use it.

```sh
just call State                                                    # needs grpcurl
just call Command '{"json": "{\"name\": \"document.create\", \"params\": {\"width\": 64, \"height\": 64}}"}'
```

The service is defined in `server/webstudio.proto`. Every client works on the same documents, which are gone
when the server stops. A request can have up to 64 MiB over HTTP/2, but over HTTP/3 only about 1,000 bytes, and
at the pinned version of Bolt only Bolt's own client can connect over HTTP/3.

## Test it

```sh
bun run test     # types, engine, server, shell, and browser tests in Google Chrome
```

The repository is a moon workspace with the projects `engine`, `server`, `web` and `tests`. Each lists its tasks
in its `moon.yml`, and builds that are up to date are skipped:

```sh
moon run engine:test     # one task
moon run :build          # the same task in every project that has it
moon run :check :test    # everything, as bun run test does
```

## Find your way around

| Path | Content |
|------|---------|
| `engine/src/` | Zig engine: documents, history, compositing, painting, filters, merging, shapes, text, file formats |
| `engine/src/sound/` | Zig audio engine for SoundFool: sessions, mixing, WAV, and bounce |
| `server/` | Optional server in Zig: static files and the gRPC service |
| `web/cli.ts` | Plays recordings on files from the command line |
| `web/home/`, `web/layers/`, `web/paths/`, `web/sound/` | Each product: its page, icon, manifest and start file |
| `docs/` | OpenMint documentation, published at `/docs/` |
| `web/src/` | Shared Svelte interface in `components/`, plus input, WebGL, recordings, recovery and translations. PhotoFool and VectorFool keep separate tools, menus, files and recovery. SoundFool has its own session shell |
| `tests/browser/` | End-to-end tests and GPU/engine comparisons |
| `tests/server/` | Server tests over HTTP/1.1, HTTP/2 and HTTP/3 |
| `web/public/fonts/` | Fonts for text layers; see `THIRD_PARTY.md` |
| `.specify/memory/constitution.md` | Project rules |
