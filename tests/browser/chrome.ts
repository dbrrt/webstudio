/** Drives an installed Chrome over the DevTools protocol, and serves the app with the Zig server. */
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";

const root = join(import.meta.dir, "../..");
/** Tests name the shortcut modifier as Control. On a Mac the editor listens for Command. */
const mod = (modifiers: number) => (process.platform === "darwin" && modifiers & 2 ? (modifiers & ~2) | 4 : modifiers);

async function until<T>(what: string, f: () => T | Promise<T>, ms = 15000): Promise<NonNullable<T>> {
  const end = Date.now() + ms;
  let last: unknown;
  while (Date.now() < end) {
    try {
      const v = await f();
      if (v) return v;
    } catch (e) {
      last = e;
    }
    await Bun.sleep(50);
  }
  throw new Error(`Timed out waiting for ${what}`, { cause: last });
}

export class Server {
  #proc?: Bun.Subprocess;
  url = "";
  port = 0;

  /** `certificate` holds the paths of a certificate and its key, and turns on HTTP/3. */
  async start(certificate: string[] = []): Promise<void> {
    const probe = Bun.listen({ hostname: "127.0.0.1", port: 0, socket: { data() {} } });
    this.port ||= probe.port;
    probe.stop(true);
    this.#proc = Bun.spawn([join(root, "zig-out/bin/webstudio-server"), join(root, "dist"), String(this.port), ...certificate], { stderr: "ignore" });
    this.url = `http://127.0.0.1:${this.port}/`;
    await until("the server", async () => (await fetch(this.url)).ok);
  }
  async stop(): Promise<void> {
    this.#proc?.kill();
    await this.#proc?.exited;
  }
}

export class Page {
  errors: string[] = [];
  requests: { url: string; method: string; body?: string }[] = [];
  #id = 0;
  #waiting = new Map<number, { ok: (v: any) => void; no: (e: Error) => void }>();

  private constructor(readonly ws: WebSocket, readonly target: string) {
    ws.onmessage = (m) => {
      const d = JSON.parse(String(m.data));
      if (d.id) {
        const w = this.#waiting.get(d.id);
        this.#waiting.delete(d.id);
        if (d.error) w?.no(new Error(d.error.message));
        else w?.ok(d.result);
      } else if (d.method === "Runtime.exceptionThrown") this.errors.push(d.params.exceptionDetails.exception?.description ?? d.params.exceptionDetails.text);
      else if (d.method === "Runtime.consoleAPICalled" && d.params.type === "error") this.errors.push(d.params.args.map((a: any) => a.value ?? a.description).join(" "));
      else if (d.method === "Network.requestWillBeSent") this.requests.push({ url: d.params.request.url, method: d.params.request.method, body: d.params.request.postData });
      else if (d.method === "Page.javascriptDialogOpening") void this.send("Page.handleJavaScriptDialog", { accept: true });
    };
  }

  static async connect(url: string, target: string): Promise<Page> {
    const ws = new WebSocket(url);
    await new Promise((ok, no) => ((ws.onopen = ok), (ws.onerror = no)));
    const p = new Page(ws, target);
    for (const d of ["Page", "Runtime", "Network"]) await p.send(`${d}.enable`);
    return p;
  }

  send(method: string, params: object = {}): Promise<any> {
    const id = ++this.#id;
    return new Promise((ok, no) => {
      this.#waiting.set(id, { ok, no });
      this.ws.send(JSON.stringify({ id, method, params }));
    });
  }

  /** Runs a function in the page. Its arguments and result must be plain data. */
  async run<A extends unknown[], T>(f: (...a: A) => T, ...args: A): Promise<Awaited<T>> {
    const r = await this.send("Runtime.evaluate", { expression: `(${f})(...${JSON.stringify(args)})`, awaitPromise: true, returnByValue: true });
    if (r.exceptionDetails) throw new Error(r.exceptionDetails.exception?.description ?? r.exceptionDetails.text);
    return r.result.value;
  }

  async open(url: string): Promise<void> {
    await this.send("Page.navigate", { url });
    await this.ready();
  }
  async ready(): Promise<void> {
    await until("the page", () => this.run(() => document.documentElement.dataset.ready === "true" && (!!document.querySelector("#tools button") || !!document.querySelector("#apps a") || !!document.querySelector("#sound"))));
  }
  wait(what: string, f: () => unknown): Promise<unknown> {
    return until(what, () => this.run(f));
  }

  async mouse(type: "mousePressed" | "mouseMoved" | "mouseReleased", x: number, y: number, modifiers = 0): Promise<void> {
    await this.send("Input.dispatchMouseEvent", { type, x, y, modifiers: mod(modifiers), button: type === "mouseMoved" ? "none" : "left", buttons: type === "mouseReleased" ? 0 : 1, clickCount: 1 });
  }
  /** Drags through points given in document pixels. */
  async drag(points: [number, number][], modifiers = 0): Promise<void> {
    const at = await this.run((list) => {
      const { app } = (globalThis as any).webstudio;
      const r = app.renderer.canvas.getBoundingClientRect();
      return list.map(([x, y]) => [r.x + ((x - app.view.x) * app.view.scale) / app.dpr, r.y + ((y - app.view.y) * app.view.scale) / app.dpr]);
    }, points);
    await this.mouse("mousePressed", at[0]![0]!, at[0]![1]!, modifiers);
    for (const [x, y] of at.slice(1)) await this.mouse("mouseMoved", x!, y!, modifiers);
    await this.mouse("mouseReleased", at.at(-1)![0]!, at.at(-1)![1]!, modifiers);
  }
  async key(key: string, modifiers = 0): Promise<void> {
    const code = key.length === 1 ? key.toUpperCase().charCodeAt(0) : { Enter: 13, Escape: 27, Delete: 46, Tab: 9, ArrowLeft: 37, ArrowUp: 38, ArrowRight: 39, ArrowDown: 40 }[key];
    const base = { key, modifiers: mod(modifiers), windowsVirtualKeyCode: code };
    await this.send("Input.dispatchKeyEvent", { type: "keyDown", ...base, ...(key === "Enter" ? { text: "\r" } : {}) });
    await this.send("Input.dispatchKeyEvent", { type: "keyUp", ...base });
  }
  type(text: string): Promise<void> {
    return this.send("Input.insertText", { text });
  }
  async screenshot(path: string): Promise<void> {
    const r = await this.send("Page.captureScreenshot", { format: "png" });
    await Bun.write(path, Buffer.from(r.data, "base64"));
  }
}

export class Chrome {
  #proc!: Bun.Subprocess;
  #dir = "";
  #port = 0;

  static async start(): Promise<Chrome> {
    const c = new Chrome();
    c.#dir = await mkdtemp(join(tmpdir(), "webstudio-chrome-"));
    c.#proc = Bun.spawn([
      process.env.CHROME ?? "google-chrome", "--headless=new", "--accept-lang=en-US", "--remote-debugging-port=0", `--user-data-dir=${c.#dir}`,
      "--no-first-run", "--no-default-browser-check", "--disable-background-networking", `--window-size=${process.env.WINDOW ?? "1000,720"}`,
      // Software rendering is the same on every machine. GPU=1 uses the graphics card, for measuring.
      ...(process.env.GPU ? ["--use-angle=gl", "--ignore-gpu-blocklist"] : ["--use-angle=swiftshader", "--enable-unsafe-swiftshader"]), "about:blank",
    ], { stderr: "ignore", stdout: "ignore" });
    const text = await until("Chrome", async () => {
      const f = Bun.file(join(c.#dir, "DevToolsActivePort"));
      return (await f.exists()) ? await f.text() : null;
    });
    c.#port = Number(text.split("\n")[0]);
    return c;
  }
  async page(): Promise<Page> {
    const t: any = await (await fetch(`http://127.0.0.1:${this.#port}/json/new?about:blank`, { method: "PUT" })).json();
    return Page.connect(t.webSocketDebuggerUrl, t.id);
  }
  /** Ends a tab without giving it a chance to react. */
  async kill(p: Page): Promise<void> {
    void p.send("Page.crash").catch(() => {});
    await Bun.sleep(300);
    await fetch(`http://127.0.0.1:${this.#port}/json/close/${p.target}`);
  }
  async stop(): Promise<void> {
    this.#proc.kill();
    await this.#proc.exited;
    await rm(this.#dir, { recursive: true, force: true, maxRetries: 5 });
  }
}
