---
title: How WebStudio is built
description: The process that turns the Zig engine and the Svelte shell into the suite.
icon: cpu
---

The suite is a static site. A browser loads the home page, then one product. The engine is Zig compiled to WebAssembly. The interface is Svelte 5. Nothing in that path needs an account or a server.

## From source to a page

1. `zig build engine` writes `engine.wasm` and `sound.wasm`.
2. `bun web/build.ts` bundles the home page, PhotoFool, VectorFool, and SoundFool into `dist/`.
3. OpenMint reads `docs/` and writes the documentation to `dist/docs/`.
4. Any static host can serve `dist/`. The Zig server in this repo is optional.

Needs Zig 0.16.0, Bun 1.3.14, and moon 2.6 or newer. `just preview` builds, then opens `http://127.0.0.1:8080`. Without just: `bun install`, `bun run build`, `bun run start`.

## What each product owns

Each product keeps its page, script, icon, and manifest in its own folder. Shared editor code stays in `web/src`. PhotoFool keeps picture tools, picture files, and its own recovery copies. VectorFool keeps drawing tools, SVG, and its own recovery copies. SoundFool keeps its own session engine and page. A WebStudio file can still move from PhotoFool to VectorFool. The WebStudio control in the top bar lists every product.

## Recordings

In PhotoFool, **File**, then **Recordings**, records the steps of an edit. Save the recording as a file. Play it on any number of images without a browser. The results have the same pixels as in the editor:

```sh
bun web/cli.ts look.json --as jpeg --to small photos/*.jpg
```

`--help` lists the options.

## Optional server

The server, built on [Bolt](https://github.com/dbrrt/bolt), serves the static site. It also offers the engine as a gRPC service over HTTP/2, and over HTTP/3 when it has a certificate. It accepts local connections only. The editor in the browser does not use that service.

```sh
just call State
just call Command '{"json": "{\"name\": \"document.create\", \"params\": {\"width\": 64, \"height\": 64}}"}'
```

The service is defined in `server/webstudio.proto`. Every client works on the same documents, which are gone when the server stops.

## What stays on the device

Opening, editing, saving, and exporting run in the browser. Image data leaves the device only when a person starts an action that says it will. After the first load, the suite can work offline.

## Test

```sh
bun run test
```

The repository is a moon workspace with the projects `engine`, `server`, `web`, and `tests`. `moon run :check :test` runs the same work as `bun run test`.
