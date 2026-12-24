# Quickstart: Layered Editor Core

Needs Zig 0.16.0, Bun 1.3.14 and, for browser tests, Google Chrome.

```sh
bun run build      # engine, shell and server
bun run start      # http://127.0.0.1:8080
bun run test       # engine, shell and browser tests
```

Checks by story: (1) drop a photo, zoom, export PNG; (2) add a second image, change its blend mode,
undo and redo; (3) paint and erase; (4) select, then create a mask; (5) add levels and edit it again;
(6) save, reload, reopen. Each is automated in `tests/browser/`.
