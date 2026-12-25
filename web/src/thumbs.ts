/** Small pictures of layers, drawn a few at a time so that they never hold up a frame. */
import type { App } from "./app.svelte.ts";

/** How much of each frame they may take, in milliseconds. */
const BUDGET = 3;

export class Thumbs {
  /** In the order in which they were asked for. One that is asked for again keeps its place. */
  #queue = new Map<number, HTMLCanvasElement>();
  #waiting = false;
  /** The longest time that one frame spent here, for tests. */
  longest = 0;

  constructor(readonly app: App) {}

  ask(id: number, canvas: HTMLCanvasElement): void {
    this.#queue.set(id, canvas);
    if (this.#waiting) return;
    this.#waiting = true;
    requestAnimationFrame(() => this.#work());
  }

  drop(id: number): void {
    this.#queue.delete(id);
  }

  get idle(): boolean {
    return this.#queue.size === 0;
  }

  #work(): void {
    this.#waiting = false;
    const start = performance.now();
    for (const [id, canvas] of this.#queue) {
      this.#queue.delete(id);
      try {
        const { width, height } = canvas;
        canvas.getContext("2d")!.putImageData(new ImageData(this.app.engine.thumb(id, width, height), width, height), 0, 0);
      } catch {
        // The layer is gone, or belongs to a document that is not open any more.
      }
      if (performance.now() - start >= BUDGET) break;
    }
    this.longest = Math.max(this.longest, performance.now() - start);
    if (!this.#queue.size) return;
    this.#waiting = true;
    requestAnimationFrame(() => this.#work());
  }
}
