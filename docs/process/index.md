---
title: How WebStudio is built
description: The process that turns the Zig engine and the Svelte shell into the suite.
icon: cpu
---

The suite is a static site. A browser loads the home page, then one product. The engine is Zig compiled to WebAssembly. The interface is Svelte 5. Nothing in that path needs an account or a server.

## From source to a page

1. `zig build engine` writes `engine.wasm`.
2. `bun web/build.ts` bundles the home page, PhotoFool, VectorFool, and SoundFool into `dist/`.
3. OpenMint reads `docs/` and writes the documentation to `dist/docs/`.
4. Any static host can serve `dist/`. The Zig server in this repo is optional.

## What each product owns

Each product keeps its page, script, icon, and manifest in its own folder. Shared editor code stays in `web/src`. PhotoFool keeps picture tools, picture files, and its own recovery copies. VectorFool keeps drawing tools, SVG, and its own recovery copies. SoundFool keeps its own session engine and page. A WebStudio file can still move from one product to the other. The WebStudio control in the top bar lists every product, so a person can move from PhotoFool to VectorFool or SoundFool without going back through the home page.

## What stays on the device

Opening, editing, saving, and exporting run in the browser. Image data leaves the device only when a person starts an action that says it will. After the first load, the suite can work offline.
