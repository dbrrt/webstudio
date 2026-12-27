---
title: Getting started
description: Open a product, make a first edit, and keep the work on this device.
icon: play
---

The suite home page lists PhotoFool, VectorFool, SoundFool, FilmFool, FigFool, and TextureFool. Pick the product that matches the work. Files stay in the browser until you save or export them.

![The WebStudio home page, with a tile for each product](/home.png)

<Steps>
  <Step title="Open the suite">
    Go to [WebStudio](https://dbrrt.github.io/webstudio/). Choose PhotoFool to edit a picture, VectorFool to draw, or SoundFool to arrange audio. The same list is in the WebStudio menu of every product.
  </Step>
  <Step title="Start the work">
    In PhotoFool, drop a picture on the page or choose **Open files**. **New document** asks for a name, a size, and a background. In VectorFool, a blank artboard is already open. In SoundFool, choose **Open the demo song**, **Import audio**, or **Add audio track**.
  </Step>
  <Step title="Make a change you can undo">
    PhotoFool and VectorFool list every step in History. **Undo** is `Ctrl+Z` or `⌘Z`. **Redo** is `Ctrl+Shift+Z` or `⌘⇧Z`. SoundFool has **Undo** and **Redo** in the Edit menu and on the top bar.
  </Step>
  <Step title="Keep the work">
    PhotoFool and VectorFool write a `.webstudio` file with **Save document**. That file keeps layers and objects. SoundFool writes a `.soundfool` file with **Save session**. To share a picture or a drawing, use **Export**. To share a mix, use **Bounce mix**.
  </Step>
</Steps>

## Where things sit

| Product | Left | Middle | Right | Bottom |
| --- | --- | --- | --- | --- |
| PhotoFool | Tool strip | Canvas and document tabs | Layers, History, colour, and the other panels | Status |
| VectorFool | Tool strip | Artboard and document tabs | Layers and Properties | Status |
| SoundFool | Files and tracks | Arrange timeline or Mix strips | Properties and inserts | Transport |
| FilmFool | Bins | Sequence viewer | | Timeline |
| FigFool | Layers | Canvas | | Status |
| TextureFool | Layers | Texture view | | Status |

Several PhotoFool or VectorFool documents can stay open as tabs. Drag a tab to change the order.

![The product menu in PhotoFool, listing every app](/photofool/switch.png)

## First jobs

- PhotoFool: [open a picture, add an adjustment, and export](/photofool/start).
- VectorFool: [draw a shape, edit a path, and export SVG](/vectorfool/start).
- SoundFool: [open the demo, mix it, and bounce a WAV](/soundfool/start).
- FilmFool: [import media, place a clip, and save a project](/filmfool/start).
- FigFool: [draw a frame, add a shape, and save a file](/figfool/start).
- TextureFool: [open a cube, paint, and save a project](/texturefool/start).

## If the page cannot start

PhotoFool and VectorFool stop with **WebStudio cannot start** when the browser lacks WebAssembly, WebGL2, OffscreenCanvas, image decoding, or dialogs. SoundFool needs WebAssembly. Update the browser, or try another one. If the engine file does not load, check the connection and reload.

## Next

- [PhotoFool overview](/photofool/)
- [VectorFool overview](/vectorfool/)
- [SoundFool overview](/soundfool/)
- [How WebStudio is built](/process/)
