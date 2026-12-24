# WebStudio

A layered image editor that runs entirely in the browser. Nothing to install, no account, and images
stay on your device. The engine is written in Zig and compiled to WebAssembly, layers are drawn with
WebGL2, and the interface is built with Svelte 5.

## Run it

Needs [Zig](https://ziglang.org) 0.16.0, [Bun](https://bun.sh) 1.3.14 and
[moon](https://moonrepo.dev) 2 (2.3.4 or newer).

```sh
just preview     # builds, then opens http://127.0.0.1:8080
```

Without [just](https://just.systems): `moon run server:start`, then open http://127.0.0.1:8080.

`dist/` can be served by any static file host. The included server is optional.

## Call the engine from a program

The server, built on [Bolt](https://github.com/dbrrt/bolt), also offers the engine as a gRPC service
over HTTP/2, and over HTTP/3 (QUIC) when it has a certificate. It accepts local connections only. The
editor in the browser does not use it.

```sh
just call State                                                    # needs grpcurl
just call Command '{"json": "{\"name\": \"document.create\", \"params\": {\"width\": 64, \"height\": 64}}"}'
```

The service is defined in `server/webstudio.proto`. Its limits, including which HTTP/3 clients work, are
in [the contract](specs/002-bolt-web-api/contracts/grpc-api.md).

## Test it

```sh
moon run :check :test   # types, engine, server, shell, and browser tests in Google Chrome
moon run engine:test    # one project
```

The repository is a [moon](https://moonrepo.dev) workspace. `engine`, `server`, `web` and `tests` are its
projects, each with its tasks in a `moon.yml`. Moon skips a task when nothing it reads has changed; add
`--force` to run it anyway.

## Find your way around

| Path | Content |
|------|---------|
| `engine/src/` | Zig engine: documents, history, compositing, painting, filters, shapes, text, file formats |
| `server/` | Optional server in Zig: static files and the gRPC service |
| `web/src/` | Svelte interface in `components/`, plus input, WebGL and recovery |
| `tests/browser/` | End-to-end tests and GPU/engine comparisons |
| `tests/server/` | Server tests over HTTP/1.1, HTTP/2 and HTTP/3 |
| `.moon/` | Moon workspace settings |
| `web/public/fonts/` | Fonts for text layers; see `THIRD_PARTY.md` |
| `specs/` | Specifications, plans and open tasks |
| `.specify/memory/constitution.md` | Project rules |
