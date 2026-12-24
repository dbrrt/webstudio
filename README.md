# WebStudio

A layered image editor that runs entirely in the browser. Nothing to install, no account, and images
stay on your device. The engine is written in Zig and compiled to WebAssembly, layers are drawn with
WebGL2, and the interface is built with Svelte 5.

## Run it

Needs [Zig](https://ziglang.org) 0.16.0 and [Bun](https://bun.sh) 1.3.14.

```sh
bun install
bun run build
bun run start    # http://127.0.0.1:8080
```

`dist/` can be served by any static file host. The included Zig server is a convenience.

## Test it

```sh
bun run test     # types, engine, server, shell, and browser tests in Google Chrome
```

## Find your way around

| Path | Content |
|------|---------|
| `engine/src/` | Zig engine: documents, history, compositing, painting, selections, file formats |
| `server/` | Optional static file server in Zig |
| `web/src/` | Svelte interface in `components/`, plus input, WebGL and recovery |
| `tests/browser/` | End-to-end tests and GPU/engine comparisons |
| `specs/` | Specifications, plans and open tasks |
| `.specify/memory/constitution.md` | Project rules |
