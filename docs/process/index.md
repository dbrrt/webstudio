---
title: How WebStudio is built
description: The process that turns the Zig engine and the Svelte shell into the suite.
icon: cpu
---

The suite is a static site. A browser loads the home page, then one product. The engine is Zig compiled to WebAssembly. The interface is Svelte 5. Nothing in that path needs an account or a server.

![The WebStudio home page, with a tile for each product](/home.png)

## From source to a page

1. `zig build engine` writes `engine.wasm`, `sound.wasm`, `film.wasm`, `fig.wasm`, and `texture.wasm`.
2. `bun web/build.ts` bundles the home page, PhotoFool, VectorFool, SoundFool, FilmFool, FigFool, and TextureFool into `dist/`.
3. OpenMint reads `docs/` and writes the documentation to `dist/docs/`.
4. Any static host can serve `dist/`. The Zig server in this repo is optional.

The toolchain is pinned: Zig 0.16.0, Bun 1.3.14, and moon 2.6.10. `just preview` builds, then opens `http://127.0.0.1:8080`. Without just: `bun install`, `bun run build`, `bun run start`.

The web build fails if the compressed download exceeds 5 MB. OpenMint is needed to build the docs. Set `OMINT`, or put `omint` or `openmint` on PATH. `DOCS_BUILD=0` skips the docs build.

## Addresses

| Path | What it serves |
| --- | --- |
| `/` | Suite home |
| `/layers/` | PhotoFool |
| `/paths/` | VectorFool |
| `/sound/` | SoundFool |
| `/film/` | FilmFool |
| `/fig/` | FigFool |
| `/texture/` | TextureFool |
| `/docs/` | This documentation |

`engine.wasm` is shared by PhotoFool and VectorFool. SoundFool loads `sound.wasm`. CSS and fonts stay at the site root.

## What each product owns

Each product keeps its page, script, icon, and manifest in its own folder.

| Product | Folder | Engine | Recovery |
| --- | --- | --- | --- |
| PhotoFool | `web/layers` | `engine.wasm` | `photofool-recovery` |
| VectorFool | `web/paths` | `engine.wasm` | `vectorfool-recovery` |
| SoundFool | `web/sound` | `sound.wasm` | None in the current page |

Shared editor code stays in `web/src`. Shared CSS and fonts stay in `web/public`. PhotoFool keeps picture tools, picture files, and its own settings under the `photofool:` prefix. VectorFool keeps drawing tools, SVG, and settings under `vectorfool:`. Language stays shared across the suite. A `.webstudio` file can still move from PhotoFool to VectorFool.

The document model, compositing, filters, selections, history, and file codecs live in Zig. The browser shell is limited to UI, input, WebGL calls, and browser APIs. Interactive rendering uses WebGL2. The engine also has a CPU compositor, which defines the correct result. Every document-changing action is a named command in one registry, so menus, shortcuts, tools, and recordings take the same path.

## Recordings

In PhotoFool, **File**, then **Recordings**, records the steps of an edit. Save the recording as a file. Play it on any number of images without a browser. The results have the same pixels as in the editor:

```sh
bun web/cli.ts recordings.json --as jpeg --to small photos/*.jpg
```

`--help` lists the options. [Recordings](/photofool/recordings) covers the editor side.

## Optional server

The server, built on [Bolt](https://github.com/dbrrt/bolt), serves the static site. It also offers the engine as a gRPC service over HTTP/2, and over HTTP/3 when it has a certificate. It accepts local connections only. The editor in the browser does not use that service.

```sh
just call State
just call Command '{"json": "{\"name\": \"document.create\", \"params\": {\"width\": 64, \"height\": 64}}"}'
```

The service is defined in `server/webstudio.proto`. Every client works on the same documents, which are gone when the server stops. The local server serves `/docs` with a looser content security policy than the app, because OpenMint pages use an inline theme script and Google Fonts. A rebuilt site is not served until `webstudio-server` is restarted.

## What stays on the device

Opening, editing, saving, and exporting run in the browser. Image and audio data leave the device only when a person starts an action that says it will. After the first load, the suite can work offline.

## Test

```sh
bun run test
```

The repository is a moon workspace with the projects `engine`, `server`, `web`, and `tests`. `moon run :check :test` runs the same work as `bun run test`. Native engine tests run without a browser. Browser tests need Chrome and `zig-out/bin/webstudio-server`.

## Docs checks

```sh
omint validate docs
omint broken-links docs --check-anchors
omint a11y docs
omint build docs --out dist/docs --base-path /docs
```

Image references in these pages use paths from the docs root, such as `/photofool/preview.png`.
