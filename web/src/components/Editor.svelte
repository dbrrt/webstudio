<script lang="ts">
  import { onMount } from "svelte";
  import { actions, matches, typed } from "../actions.ts";
  import type { App, Values } from "../app.svelte.ts";
  import { fromHex } from "../color.ts";
  import { moveCrop } from "../crop.ts";
  import { Renderer } from "../renderer.ts";
  import { Tools } from "../tools.ts";
  import { around } from "../view.ts";
  import ActionButton from "./ActionButton.svelte";
  import AskDialog from "./AskDialog.svelte";
  import Crop from "./Crop.svelte";
  import ExportDialog from "./ExportDialog.svelte";
  import Finder from "./Finder.svelte";
  import Aids from "./Aids.svelte";
  import Handles from "./Handles.svelte";
  import PathEditor from "./PathEditor.svelte";
  import Panels from "./Panels.svelte";
  import ShortcutDialog from "./ShortcutDialog.svelte";
  import Rulers from "./Rulers.svelte";
  import StatusBar from "./StatusBar.svelte";
  import Tabs from "./Tabs.svelte";
  import ToolOptions from "./ToolOptions.svelte";
  import ToolStrip from "./ToolStrip.svelte";
  import TopBar from "./TopBar.svelte";
  import Working from "./Working.svelte";
  import { tr } from "../i18n.ts";
  let { app }: { app: App } = $props();

  // svelte-ignore state_referenced_locally (the app never changes)
  const all = actions(app);
  const action = (id: string) => all.find((a) => a.id === id)!;
  let canvas: HTMLCanvasElement;
  let overlay: SVGSVGElement;
  let tools: Tools;
  let [width, height] = $state([0, 0]);
  $effect.pre(() => void (app.room = [width, height]));
  const angle = $derived(app.doc ? (app.view.angle ?? 0) : 0);
  /** A turned canvas is larger, so that it still covers every corner. */
  const size = $derived(around(width, height, angle));

  onMount(() => {
    const bright = matchMedia("(prefers-color-scheme: light)");
    let workspace: [number, number, number] = [0, 0, 0];
    /** Applies the appearance, also to what the graphics card draws around the picture. */
    const dress = () => {
      document.documentElement.dataset.look = app.look === "system" ? (bright.matches ? "light" : "dark") : app.look;
      const css = getComputedStyle(document.documentElement).getPropertyValue("--workspace").trim();
      workspace = fromHex(css).map((v) => v / 255) as [number, number, number];
    };
    dress();
    const changed = () => {
      dress();
      frame();
    };
    bright.addEventListener("change", changed);
    const still = matchMedia("(prefers-reduced-motion: reduce)");
    let queued = false;
    const frame = () => {
      if (queued) return;
      queued = true;
      requestAnimationFrame((time) => {
        queued = false;
        try {
          app.renderer.cover = app.target === "selection";
          if (app.renderer.draw(app.doc, app.view, workspace, app.dpr, still.matches ? 0 : time / 1000)) frame();
        } catch (e) {
          return app.fail(e);
        }
        if (app.doc?.selection && !app.renderer.cover && !still.matches && !app.renderer.lost) setTimeout(frame, 80);
      });
    };
    app.onFrame = frame;
    app.renderer = new Renderer(canvas, app.engine, frame);
    tools = new Tools(app, canvas, overlay);
    $effect(() => {
      void app.target;
      frame();
    });
    $effect(() => {
      void app.look;
      changed();
    });
    $effect(() => {
      void app.tool;
      void app.doc;
      void app.view;
      void app.options.combine;
      tools.syncCursor();
    });
    const observer = new ResizeObserver(() => {
      canvas.width = Math.max(1, Math.round(canvas.clientWidth * app.dpr));
      canvas.height = Math.max(1, Math.round(canvas.clientHeight * app.dpr));
      frame();
    });
    observer.observe(canvas);
    return () => {
      observer.disconnect();
      bright.removeEventListener("change", changed);
    };
  });

  function keydown(e: KeyboardEvent) {
    if (app.dialog || tools.dragging) return;
    const field = e.target instanceof HTMLElement && e.target.matches("input:not([type=range]):not([type=checkbox]), select, textarea");
    if (field && !matches(e, "Mod+K")) return;
    if (app.tool === "crop" && app.crop && (e.key === "Enter" || e.key === "Escape")) {
      const clickable = e.target instanceof HTMLElement && e.target.matches("button, a");
      if (e.key === "Escape" || !clickable) {
        e.preventDefault();
        if (e.key === "Enter") app.applyCrop();
        else app.crop = null;
        return;
      }
    }
    if (e.key.startsWith("Arrow") && !e.shiftKey && document.activeElement === canvas && app.doc) {
      e.preventDefault();
      const [dx, dy] = { ArrowLeft: [-1, 0], ArrowRight: [1, 0], ArrowUp: [0, -1], ArrowDown: [0, 1] }[e.key] as [number, number];
      if (app.tool === "crop" && app.crop) app.crop = moveCrop(app.crop, dx, dy, app.doc.width, app.doc.height);
      else if (["rectangle", "ellipse", "lasso", "polygon", "magnetic"].includes(app.tool) && app.doc.selection) app.run("select.move", { dx, dy }, "nudge-selection");
      else if ((app.tool === "move" || app.tool === "select" || app.tool === "transform") && app.layer) app.run("layer.move", { id: app.layer.id, dx, dy, ...(app.also.length ? { also: app.also } : {}) }, `nudge-${app.layer.id}`);
      else app.pan(dx * 40, dy * 40);
      return;
    }
    const a = all.find((x) => x.keys && (app.typedKeys || !typed(x.keys)) && matches(e, x.keys));
    if (!a) return;
    // Let the browser's own paste event bring images from other apps without asking for clipboard access.
    if (a.id === "paste" && a.keys === "Mod+V" && !app.clipboardOwn) return;
    e.preventDefault();
    if (a.needs && !app.doc) return;
    if (a.needs === "layer" && !app.layer) return app.notice(tr("Choose a layer first."));
    if (a.needs === "selection" && !app.doc!.selection) return app.notice(tr("Select an area first."));
    void a.run();
  }

  function answered(v: Values | null) {
    const d = app.dialog;
    app.dialog = null;
    if (d?.kind === "ask") d.answer(v);
  }

  function paste(e: ClipboardEvent) {
    if (app.dialog || tools.dragging) return;
    const field = e.target instanceof HTMLElement && (e.target.matches("input:not([type=range]):not([type=checkbox]), select, textarea") || e.target.isContentEditable);
    if (field) return;
    const files = [...(e.clipboardData?.files ?? [])];
    if (!files.length && e.clipboardData?.items) {
      for (const item of e.clipboardData.items) {
        if (item.kind !== "file") continue;
        const file = item.getAsFile();
        if (file) files.push(file);
      }
    }
    e.preventDefault();
    void app.pasteFiles(files);
  }

  function drop(e: DragEvent) {
    if (!e.dataTransfer?.files.length) return;
    e.preventDefault();
    void app.openFiles(e.dataTransfer.files, document.getElementById("layers")?.contains(e.target as Node) ? "layer" : "document");
  }
</script>

<svelte:window onkeydown={keydown} ondrop={drop} onblur={() => (app.clipboardOwn = false)}
  ondragover={(e) => e.dataTransfer?.types.includes("Files") && e.preventDefault()}
  onpaste={paste}
  onbeforeunload={(e) => app.state.documents.some((d) => app.unsaved(d.id)) && e.preventDefault()} />

<TopBar {app} {action} />
<ToolOptions {app} {action} />
<ToolStrip {app} {action} />
<Tabs {app} />
<main bind:clientWidth={width} bind:clientHeight={height}>
  <div id="stage" style:width={angle ? `${size[0]}px` : null} style:height={angle ? `${size[1]}px` : null} style:left={angle ? `${(width - size[0]) / 2}px` : null}
    style:top={angle ? `${(height - size[1]) / 2}px` : null} style:rotate={angle ? `${angle}deg` : null}>
  <!-- svelte-ignore a11y_no_noninteractive_tabindex (keys pan the view and move layers) -->
  <canvas id="canvas" tabindex="0" aria-label={tr("Document")} bind:this={canvas}></canvas>
  {#if app.doc}<Aids {app} doc={app.doc} />{/if}
  <svg id="overlay" aria-hidden="true" bind:this={overlay}></svg>
  {#if app.doc && app.tool === "crop"}{#key app.doc.id}<Crop {app} doc={app.doc} />{/key}{/if}
  {#if app.doc && app.layer && app.tool === "transform"}<Handles {app} doc={app.doc} layer={app.layer} />{/if}
  {#if app.doc && (app.tool === "pen" || app.tool === "direct")}{#key app.doc.id}<PathEditor {app} />{/key}{/if}
  </div>
  {#if app.doc && app.aids.rulers && !angle}<Rulers {app} {width} {height} />{/if}
  {#if !app.doc}
    <section id="start">
      <h1>{app.kind === "paths" ? tr("Draw a shape to start") : tr("Open an image to start")}</h1>
      <p>{app.kind === "paths" ? tr("Drop an SVG or WebStudio file here. Files stay on this device.") : tr("Drop a PNG, JPEG, WebP, PSD, PSB or WebStudio file here. Files stay on this device.")}</p>
      <div class="buttons">
        <ActionButton {app} action={action("new")} text={tr("New document")} />
        <ActionButton {app} action={action("open")} text={tr("Open files")} primary />
      </div>
    </section>
  {/if}
  <div id="notices">
    {#if app.working && app.dialog?.kind !== "ask"}
      <div class="notice"><Working {app} /><button type="button" onclick={() => app.cancelChange()}>{tr("Cancel")}</button></div>
    {/if}
    {#each app.notices as n (n.id)}
      <div class={["notice", { error: n.kind === "error" }]} role={n.kind === "error" ? "alert" : "status"}>
        <span>{n.text}</span><button type="button" onclick={() => app.dismiss(n.id)}>{tr("Dismiss")}</button>
      </div>
    {/each}
  </div>
</main>
{#if app.doc}
  <Panels {app} doc={app.doc} {action} />
  <StatusBar {app} doc={app.doc} {action} />
{/if}
{#if app.dialog?.kind === "ask"}
  <AskDialog {app} question={app.dialog.question} done={answered} />
{:else if app.dialog?.kind === "export" && app.doc}
  <ExportDialog {app} done={() => (app.dialog = null)} />
{:else if app.dialog?.kind === "finder"}
  <Finder {app} {all} done={() => app.dialog?.kind === "finder" && (app.dialog = null)} />
{:else if app.dialog?.kind === "shortcuts"}
  <ShortcutDialog {app} {all} done={() => (app.dialog = null)} />
{/if}
