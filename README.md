# WebStudio

A layered image editor that runs entirely in the browser. Nothing to install, no account, and images
stay on your device. The engine is written in Zig and compiled to WebAssembly, layers are drawn with
WebGL2, and the interface is built with Svelte 5.

![A poster with mountains, a sun and a title, next to the histogram and the list of its layers](docs/editor.png)

Adjustments, such as this curve, are layers of their own and can be changed at any time:

![A curves adjustment that adds contrast to the poster](docs/curves.png)

Shapes and text stay editable. Here the pen moves the points of a mountain ridge:

![The pen tool with the points and handles of a path, and its settings in the panel](docs/path.png)

## Run it

Needs [Zig](https://ziglang.org) 0.16.0, [Bun](https://bun.sh) 1.3.14 and [moon](https://moonrepo.dev) 2.6 or newer.

```sh
just preview     # builds, then opens http://127.0.0.1:8080
```

Without [just](https://just.systems): `bun install`, `bun run build`, `bun run start`.

`dist/` can be served by any static file host. The included server is optional.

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
| `server/` | Optional server in Zig: static files and the gRPC service |
| `web/cli.ts` | Plays recordings on files from the command line |
| `web/src/` | Svelte interface in `components/`, plus input, WebGL, recordings and recovery |
| `tests/browser/` | End-to-end tests and GPU/engine comparisons |
| `tests/server/` | Server tests over HTTP/1.1, HTTP/2 and HTTP/3 |
| `web/public/fonts/` | Fonts for text layers; see `THIRD_PARTY.md` |
| `.specify/memory/constitution.md` | Project rules |
