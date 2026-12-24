import { flushSync } from "svelte";
import { SvelteMap } from "svelte/reactivity";
import { EngineError, type Doc, type Engine, type Layer, type State } from "./engine.ts";
import type { Renderer, View } from "./renderer.ts";
import type { Color } from "./color.ts";
import { decode } from "./images.ts";
import { MIN_ZOOM, zoomAt } from "./view.ts";

export type ToolName = "hand" | "move" | "brush" | "eraser" | "fill" | "picker" | "rectangle" | "ellipse" | "lasso" | "similar" | "crop";

export interface Options {
  color: Color;
  /** The second color, which waits to be swapped with the first. */
  back: Color;
  size: number;
  hardness: number;
  opacity: number;
  pressureSize: boolean;
  pressureOpacity: boolean;
  tolerance: number;
  contiguous: boolean;
  combine: "replace" | "add" | "subtract" | "intersect";
}

export interface Field {
  key: string;
  label: string;
  value: number | string | boolean;
  min?: number;
  max?: number;
  step?: number;
  options?: [string, string][];
}
export type Values = Record<string, number | string | boolean>;
export interface Question {
  title: string;
  submit: string;
  fields: Field[];
  note?: string;
}
export type Dialog = { kind: "ask"; question: Question; answer: (v: Values | null) => void } | { kind: "export" } | { kind: "finder" };
export interface Notice {
  id: number;
  text: string;
  kind: "info" | "error";
}

/** Everything the interface shows. Components read it directly and Svelte tracks what they use. */
export class App {
  state: State = $state.raw({ documents: [], active: null });
  tool: ToolName = $state("hand");
  options: Options = $state({
    color: [38, 92, 140], back: [255, 255, 255], size: 40, hardness: 0.8, opacity: 1, pressureSize: true, pressureOpacity: false,
    tolerance: 24, contiguous: true, combine: "replace",
  });
  /** Which panels are expanded. */
  panels = $state({ color: true, properties: true, layers: true });
  /** Whether painting goes to the active layer's mask. */
  editMask = $state(false);
  dialog: Dialog | null = $state.raw(null);
  notices: Notice[] = $state.raw([]);
  #noticeId = 0;
  renderer!: Renderer;
  views = new SvelteMap<number, View>();
  saved = new SvelteMap<number, number>();
  /** Asks for the canvas to be drawn again. */
  onFrame: () => void = () => {};

  constructor(readonly engine: Engine) {}

  get doc(): Doc | null {
    return this.state.active;
  }
  get layer(): Layer | null {
    return this.doc?.layers.find((l) => l.id === this.doc!.layer) ?? null;
  }
  get view(): View {
    return (this.doc && this.views.get(this.doc.id)) ?? { x: 0, y: 0, scale: 1 };
  }
  set view(v: View) {
    if (this.doc) this.views.set(this.doc.id, v);
    this.onFrame();
  }
  get dpr(): number {
    return globalThis.devicePixelRatio || 1;
  }
  get target(): "pixels" | "mask" {
    return this.editMask && this.layer?.mask ? "mask" : "pixels";
  }

  unsaved(id: number): boolean {
    const d = this.state.documents.find((x) => x.id === id);
    return !!d && d.revision !== (this.saved.get(id) ?? 0);
  }

  refresh(): void {
    this.state = this.engine.state();
    if (!this.layer?.mask) this.editMask = false;
    if (this.doc && !this.views.has(this.doc.id)) {
      // The panels and tabs take room from the canvas, so they have to be in place before fitting.
      flushSync();
      this.fit();
    }
    this.onFrame();
  }

  notice(text: string, kind: "info" | "error" = "info"): void {
    const id = ++this.#noticeId;
    this.notices = [...this.notices, { id, text, kind }].slice(-3);
    setTimeout(() => this.dismiss(id), Math.max(6000, text.length * 80));
  }

  dismiss(id: number): void {
    this.notices = this.notices.filter((n) => n.id !== id);
  }

  /** Shows a form. Resolves to null when dismissed. */
  ask(question: Question): Promise<Values | null> {
    return new Promise((answer) => (this.dialog = { kind: "ask", question, answer }));
  }

  fail(e: unknown): void {
    if (e instanceof EngineError && (e.code === "NothingToUndo" || e.code === "NothingToRedo")) return this.notice(e.message);
    this.notice(e instanceof Error ? e.message : String(e), "error");
  }

  /** Runs an engine command. Returns whether it worked. */
  run(name: string, params: object = {}, coalesce = ""): boolean {
    try {
      this.engine.command(name, params, coalesce);
      this.refresh();
      return true;
    } catch (e) {
      this.fail(e);
      return false;
    }
  }

  setColors(color: Color, back: Color): void {
    Object.assign(this.options, { color, back });
  }

  fit(): void {
    const c = this.renderer.canvas;
    const d = this.doc;
    if (!d) return;
    const [w, h] = [c.clientWidth * this.dpr, c.clientHeight * this.dpr];
    const scale = Math.max(MIN_ZOOM * this.dpr, Math.min((w * 0.92) / d.width, (h * 0.94) / d.height, this.dpr));
    this.view = { scale, x: d.width / 2 - w / 2 / scale, y: d.height / 2 - h / 2 / scale };
  }

  zoom(factor: number, px = this.renderer.canvas.width / 2, py = this.renderer.canvas.height / 2): void {
    this.view = zoomAt(this.view, px, py, this.view.scale * factor, this.dpr);
  }

  zoomTo(scale: number): void {
    this.zoom((scale * this.dpr) / this.view.scale);
  }

  async openFiles(files: Iterable<File>, place: "document" | "layer"): Promise<void> {
    for (const file of files) {
      try {
        const bytes = new Uint8Array(await file.arrayBuffer());
        const name = file.name.replace(/\.[^.]*$/, "") || "Untitled";
        const info = this.engine.probe(bytes);
        if (info.format === "native" || info.format === "psd") {
          const warnings = this.engine.open(bytes, name);
          if (warnings.length) this.notice(`Some of ${file.name} could not be kept. ${warnings.join(" ")}`);
        } else {
          const px = await decode(new Blob([bytes], { type: `image/${info.format}` }));
          this.engine.addImage(px.data, px.width, px.height, name, place === "document" || !this.doc);
        }
        this.refresh();
      } catch (e) {
        this.notice(`${file.name}: ${e instanceof Error ? e.message : e}`, "error");
      }
    }
  }
}
