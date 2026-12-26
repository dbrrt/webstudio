import { baseOf, MODES, PLANE, type Doc, type Engine, type Layer, type Settings, type Tile } from "./engine.ts";
import { COMBINE_FRAGMENT, FULL_VERTEX, PRESENT_FRAGMENT, TILE_FRAGMENT, TILE_VERTEX } from "./shaders.ts";
import { tr } from "./i18n.ts";

const SIZE = 256;
/** Milliseconds without zooming before the sharp image is made. */
const SETTLE = 120;

/** Document position of the top-left corner, and device pixels per document pixel. */
export interface View {
  x: number;
  y: number;
  scale: number;
  /** How far the view is turned clockwise, in degrees. The page turns the canvas, so drawing does not depend on it. */
  angle?: number;
}

/**
 * Level of detail. EXACT holds stored colors for 100% zoom and above; 0 holds the same pixels
 * premultiplied, for filtering; 1 to 4 average 2 to 16 pixels per side.
 */
type Lod = number;
const EXACT: Lod = -1;
const COARSEST: Lod = 4;
const lodFor = (scale: number): Lod => (scale >= 1 ? EXACT : Math.min(COARSEST, Math.floor(-Math.log2(scale) + 1e-9)));

/** One texture's worth of a plane at some level of detail. */
interface Piece {
  x: number;
  y: number;
  /** Identifies the content. */
  key: string;
  /** Address of the pixels, for levels that are not averaged. */
  ptr: number;
  /** Whether 8 bits are not enough. */
  deep: boolean;
}

const colored = (plane: number) => plane !== PLANE.mask && plane !== PLANE.selection;
/** The pixels of a layer with its filters. */
const own = (l: Layer): number => l.filtered || l.flat ? PLANE.filtered : PLANE.pixels;
const BEHIND: number[] = [PLANE.behind, PLANE.behind2, PLANE.behind3];
/** What is drawn on top of the effects behind: the pixels, or what effects on them made of them. */
const front = (l: Layer): number => l.face ? PLANE.face : own(l);
/** The planes that show a pixel layer. */
const planes = (l: Layer): number[] => [...BEHIND.slice(0, l.behind.length), ...(l.behind.length && l.face ? [own(l)] : []), front(l)];

const shows = (l: Layer) => l.visible && l.opacity > 0;

interface Target {
  fbo: WebGLFramebuffer;
  tex: WebGLTexture;
}

interface Program {
  id: WebGLProgram;
  at: (name: string) => WebGLUniformLocation | null;
}

/** How the shader applies an adjustment, and its settings; see `Adjustment.apply` in the engine. */
function adjusting(a: Settings): [kind: number, params: number[]] {
  if ("hue_saturation" in a) return [2, [a.hue_saturation.hue, a.hue_saturation.saturation, a.hue_saturation.lightness]];
  if ("black_white" in a) return [3, [a.black_white.red / 100, a.black_white.green / 100, a.black_white.blue / 100]];
  if ("threshold" in a || "gradient_map" in a) return [3, [0.3, 0.59, 0.11]];
  if ("vibrance" in a) return [4, [a.vibrance.vibrance / 100, a.vibrance.saturation / 100, 0]];
  if ("lookup" in a) return [7, [0, 0, 0]];
  if ("channel_mixer" in a) return [5, [0, 0, 0]];
  if ("photo_filter" in a) return [a.photo_filter.keep ? 6 : 5, [0, 0, 0]];
  return [1, [0, 0, 0]];
}

/** The matrix of adjustments that have one, column by column, and what is added. */
function mixing(a: Settings): [matrix: number[], add: number[]] | null {
  if ("photo_filter" in a) {
    const { color, density } = a.photo_filter;
    return [[0, 1, 2].flatMap((from) => color.map((c, to) => (from === to ? 1 - density / 100 + (density * c) / 25500 : 0))), [0, 0, 0]];
  }
  if (!("channel_mixer" in a)) return null;
  const m = a.channel_mixer;
  const to = ["red", "green", "blue"];
  return [to.flatMap((from) => to.map((t) => m[`${t}_${from}`]! / 100)), to.map((t) => m[`${t}_add`]! / 100)];
}

export class Renderer {
  #gl: WebGL2RenderingContext;
  #tile!: Program;
  #combine!: Program;
  #present!: Program;
  /** Render targets by size: full, reduced while zooming, and document size for checks. */
  #pools = new Map<string, { all: Target[]; free: Target[] }>();
  #free: Target[] = [];
  #targets: Target[] = [];
  #canvasSize = "";
  #size = [0, 0];
  #float = false;
  #textures = new Map<string, { tex: WebGLTexture; used: number }>();
  #luts = new Map<string, WebGLTexture>();
  #cubes = new Map<string, WebGLTexture>();
  #lists = new Map<string, Tile[]>();
  #pieces = new Map<string, Piece[]>();
  #lod: Lod = EXACT;
  #version = -1;
  #frame = 0;
  /** Whether what is not selected shows in red instead of an outline. */
  cover = false;
  /** The last finished image, reused while only the selection outline moves. */
  #last: { key: string; view: View; image: Target; selection: Target | null } | null = null;
  /** The layers below the active one, reused while a stroke is painted. */
  #below: { key: string; image: Target } | null = null;
  #blank!: WebGLTexture;
  /** What the canvas shows, and when a reduced image may be replaced by a sharp one. */
  #shown: { key: string; view: View; lod: Lod; reduced: boolean; settle: number } | null = null;
  /** Work per frame, in layers times pixels, above which zooming uses reduced images. */
  reduceAbove = 6_000_000;
  lost = false;

  constructor(readonly canvas: HTMLCanvasElement, readonly engine: Engine, onRestore: () => void) {
    const gl = canvas.getContext("webgl2", { alpha: false, antialias: false, depth: false, powerPreference: "high-performance" });
    if (!gl) throw new Error(tr("WebStudio needs WebGL2, which this browser does not offer or has turned off."));
    this.#gl = gl;
    canvas.addEventListener("webglcontextlost", (e) => {
      e.preventDefault();
      this.lost = true;
    });
    canvas.addEventListener("webglcontextrestored", () => {
      // Only copies lived on the GPU, so everything can be uploaded again.
      this.lost = false;
      this.#textures.clear();
      this.#luts.clear();
      this.#cubes.clear();
      this.#pools.clear();
      this.#canvasSize = "";
      this.#shown = null;
      this.#last = null;
      this.#below = null;
      this.#size = [0, 0];
      this.#init();
      onRestore();
    });
    this.#init();
  }

  #init(): void {
    const gl = this.#gl;
    this.#float = !!gl.getExtension("EXT_color_buffer_float") || !!gl.getExtension("EXT_color_buffer_half_float");
    this.#tile = this.#program(TILE_VERTEX, TILE_FRAGMENT);
    this.#combine = this.#program(FULL_VERTEX, COMBINE_FRAGMENT);
    this.#present = this.#program(FULL_VERTEX, PRESENT_FRAGMENT);
    gl.bindVertexArray(gl.createVertexArray());
    gl.pixelStorei(gl.UNPACK_ALIGNMENT, 1);
    gl.blendFunc(gl.ONE, gl.ONE_MINUS_SRC_ALPHA);
    this.#blank = this.#texture();
    gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA8, 1, 1, 0, gl.RGBA, gl.UNSIGNED_BYTE, new Uint8Array(4));
  }

  #program(vertex: string, fragment: string): Program {
    const gl = this.#gl;
    const id = gl.createProgram();
    for (const [type, source] of [[gl.VERTEX_SHADER, vertex], [gl.FRAGMENT_SHADER, fragment]] as const) {
      const shader = gl.createShader(type)!;
      gl.shaderSource(shader, source);
      gl.compileShader(shader);
      if (!gl.getShaderParameter(shader, gl.COMPILE_STATUS) && !gl.isContextLost()) throw new Error(gl.getShaderInfoLog(shader) ?? "Shader error");
      gl.attachShader(id, shader);
    }
    gl.linkProgram(id);
    if (!gl.getProgramParameter(id, gl.LINK_STATUS) && !gl.isContextLost()) throw new Error(gl.getProgramInfoLog(id) ?? "Program error");
    const cache = new Map<string, WebGLUniformLocation | null>();
    return {
      id,
      at: (name) => {
        if (!cache.has(name)) cache.set(name, gl.getUniformLocation(id, name));
        return cache.get(name)!;
      },
    };
  }

  #texture(): WebGLTexture {
    const gl = this.#gl;
    const tex = gl.createTexture()!;
    gl.bindTexture(gl.TEXTURE_2D, tex);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.NEAREST);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.NEAREST);
    return tex;
  }

  /** Chooses the size of the targets that follow. */
  #use(w: number, h: number): void {
    const key = `${w}x${h}`;
    let pool = this.#pools.get(key);
    if (!pool) this.#pools.set(key, (pool = { all: [], free: [] }));
    this.#targets = pool.all;
    this.#free = pool.free;
    this.#size = [w, h];
  }

  #drop(key: string): void {
    for (const t of this.#pools.get(key)?.all ?? []) {
      this.#gl.deleteFramebuffer(t.fbo);
      this.#gl.deleteTexture(t.tex);
    }
    this.#pools.delete(key);
  }

  /** A target whose content is undefined, bound for drawing. */
  #target(): Target {
    const gl = this.#gl;
    let t = this.#free.pop();
    if (!t) {
      const [w, h] = this.#size as [number, number];
      const make = (): Target => {
        const tex = this.#texture();
        gl.texStorage2D(gl.TEXTURE_2D, 1, this.#float ? gl.RGBA16F : gl.RGBA8, w, h);
        const fbo = gl.createFramebuffer()!;
        gl.bindFramebuffer(gl.FRAMEBUFFER, fbo);
        gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, tex, 0);
        return { fbo, tex };
      };
      t = make();
      if (this.#float && gl.checkFramebufferStatus(gl.FRAMEBUFFER) !== gl.FRAMEBUFFER_COMPLETE) {
        this.#float = false;
        t = make();
      }
      this.#targets.push(t);
    }
    gl.bindFramebuffer(gl.FRAMEBUFFER, t.fbo);
    gl.viewport(0, 0, this.#size[0]!, this.#size[1]!);
    return t;
  }

  /** A target cleared to one value in every channel. */
  #take(clear = 0): Target {
    const gl = this.#gl;
    const t = this.#target();
    gl.clearColor(clear, clear, clear, clear);
    gl.clear(gl.COLOR_BUFFER_BIT);
    return t;
  }

  #copy(from: Target): Target {
    const gl = this.#gl;
    const [w, h] = this.#size as [number, number];
    const to = this.#target();
    gl.bindFramebuffer(gl.READ_FRAMEBUFFER, from.fbo);
    gl.blitFramebuffer(0, 0, w, h, 0, 0, w, h, gl.COLOR_BUFFER_BIT, gl.NEAREST);
    gl.bindFramebuffer(gl.FRAMEBUFFER, to.fbo);
    return to;
  }

  #list(id: number, plane: number): Tile[] {
    const key = `${id}:${plane}`;
    let list = this.#lists.get(key);
    if (!list) this.#lists.set(key, (list = this.engine.tiles(id, plane)));
    return list;
  }

  /** The pieces of a plane at a level of detail. */
  #split(id: number, plane: number, lod: Lod, fill = 0): Piece[] {
    const name = `${id}:${plane}:${lod}`;
    let out = this.#pieces.get(name);
    if (out) return out;
    const list = this.#list(id, plane);
    if (lod <= 0) out = list.map((t) => ({ x: t.x, y: t.y, key: `${t.gen}${lod === EXACT ? "e" : "f"}`, ptr: t.ptr, deep: t.deep }));
    else {
      const groups = new Map<string, { x: number; y: number; parts: string[]; deep: boolean }>();
      for (const t of list) {
        const [x, y] = [t.x >> lod, t.y >> lod];
        const at = `${x},${y}`;
        let g = groups.get(at);
        if (!g) groups.set(at, (g = { x, y, parts: [], deep: false }));
        g.deep ||= t.deep;
        g.parts.push(`${t.x},${t.y}=${t.gen}`);
      }
      out = [...groups.values()].map((g) => ({ x: g.x, y: g.y, key: `${lod}/${fill}/${g.parts.sort().join(" ")}`, ptr: 0, deep: g.deep }));
    }
    this.#pieces.set(name, out);
    return out;
  }

  /** Binds a piece's texture, making it first if needed. */
  #upload(t: Piece, id: number, plane: number, lod: Lod): void {
    const gl = this.#gl;
    const hit = this.#textures.get(t.key);
    if (hit) {
      hit.used = this.#frame;
      gl.bindTexture(gl.TEXTURE_2D, hit.tex);
      return;
    }
    const bytes = colored(plane) ? 4 : 1;
    const wide = t.deep && this.#float;
    const data = wide ? this.engine.wide(id, plane, lod, t.x, t.y) : lod > 0 ? this.engine.coarse(id, plane, lod, t.x, t.y) : this.engine.bytes(t.ptr, SIZE * SIZE * bytes);
    const tex = this.#texture();
    // Averaged pieces are premultiplied already, and so are those from `wide`.
    gl.pixelStorei(gl.UNPACK_PREMULTIPLY_ALPHA_WEBGL, !wide && bytes === 4 && lod === 0);
    const [internal, format] = bytes === 4 ? [wide ? gl.RGBA16F : gl.RGBA8, gl.RGBA] : [wide ? gl.R16F : gl.R8, gl.RED];
    gl.texImage2D(gl.TEXTURE_2D, 0, internal, SIZE, SIZE, 0, format, wide ? gl.FLOAT : gl.UNSIGNED_BYTE, data);
    gl.pixelStorei(gl.UNPACK_PREMULTIPLY_ALPHA_WEBGL, false);
    if (lod !== EXACT) {
      gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR_MIPMAP_LINEAR);
      gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.LINEAR);
      gl.generateMipmap(gl.TEXTURE_2D);
    }
    this.#textures.set(t.key, { tex, used: this.#frame });
  }

  /**
   * Draws the visible tiles of one plane into the bound target. With `layer`, its mask, opacity and
   * blend mode apply; modes other than normal read the image below from `back`. With `clip`, only what is
   * already there is painted on.
   */
  #tiles(id: number, plane: number, x: number, y: number, view: View, layer?: Layer, back?: Target, fill = 0, clip = false): void {
    const gl = this.#gl;
    const p = this.#tile;
    const [w, h] = this.#size as [number, number];
    const lod = this.#lod;
    const mode = layer ? MODES.indexOf(layer.mode) : 0;
    const masked = !!layer?.mask && layer.mask_enabled;
    const masks = masked ? new Map(this.#split(id, PLANE.mask, lod, layer!.mask_fill).map((t) => [`${t.x},${t.y}`, t])) : null;
    gl.useProgram(p.id);
    gl.uniform2f(p.at("u_target"), w, h);
    gl.uniform1i(p.at("u_tile"), 0);
    gl.uniform1i(p.at("u_mask"), 1);
    gl.uniform1i(p.at("u_back"), 2);
    gl.uniform1i(p.at("u_mode"), mode);
    gl.uniform1i(p.at("u_straight"), lod === EXACT && colored(plane) ? 1 : 0);
    this.#bind(1, this.#blank);
    this.#bind(2, back?.tex ?? this.#blank);
    // What was left there can be the target itself, and then nothing would be drawn.
    this.#bind(3, this.#blank);
    gl.uniform1i(p.at("u_clip"), clip ? 1 : 0);
    if (layer && mode === 0) gl.enable(gl.BLEND);
    if (clip) gl.blendFunc(gl.DST_ALPHA, gl.ONE_MINUS_SRC_ALPHA);
    // Effects need to know what the layer's own pixels hide.
    const pieces = (kind: number) => new Map(this.#split(id, kind, lod).map((t) => [`${t.x},${t.y}`, t]));
    const hiding = layer && BEHIND.includes(plane) ? pieces(own(layer)) : null;
    const fronts = hiding && layer!.face ? pieces(PLANE.face) : null;
    gl.uniform1i(p.at("u_own"), 3);
    gl.uniform1i(p.at("u_front"), 5);
    this.#bind(5, this.#blank);
    const span = SIZE << Math.max(0, lod); // document pixels per piece
    const size = span * view.scale;
    for (const t of this.#split(id, plane, lod, fill)) {
      const px = (t.x * span + x - view.x) * view.scale;
      const py = (t.y * span + y - view.y) * view.scale;
      if (px >= w || py >= h || px + size <= 0 || py + size <= 0) continue;
      const mask = masks?.get(`${t.x},${t.y}`);
      if (mask) {
        gl.activeTexture(gl.TEXTURE1);
        this.#upload(mask, id, PLANE.mask, lod);
      }
      const hides = hiding?.get(`${t.x},${t.y}`);
      if (hides) {
        gl.activeTexture(gl.TEXTURE3);
        this.#upload(hides, id, own(layer!), lod);
        const drawn = fronts ? fronts.get(`${t.x},${t.y}`) : hides;
        gl.activeTexture(gl.TEXTURE5);
        if (drawn) this.#upload(drawn, id, front(layer!), lod);
        else gl.bindTexture(gl.TEXTURE_2D, this.#blank);
      }
      gl.uniform1f(p.at("u_left"), hides ? (layer!.face ? 1 : layer!.fill) : -1);
      gl.uniform1i(p.at("u_masked"), mask ? 1 : 0);
      gl.uniform1f(p.at("u_opacity"), (layer?.opacity ?? 1) * (masked && !mask ? layer!.mask_fill / 255 : 1));
      gl.activeTexture(gl.TEXTURE0);
      this.#upload(t, id, plane, lod);
      gl.uniform3f(p.at("u_quad"), px, py, size);
      gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4);
    }
    gl.disable(gl.BLEND);
    if (clip) gl.blendFunc(gl.ONE, gl.ONE_MINUS_SRC_ALPHA);
  }

  #bind(unit: number, tex: WebGLTexture): void {
    this.#gl.activeTexture(this.#gl.TEXTURE0 + unit);
    this.#gl.bindTexture(this.#gl.TEXTURE_2D, tex);
  }

  #lut(layer: Layer): WebGLTexture {
    const gl = this.#gl;
    const key = JSON.stringify(layer.adjustment);
    let tex = this.#luts.get(key);
    if (!tex) {
      const data = this.engine.lut(layer.id).map((v) => v / 255);
      gl.activeTexture(gl.TEXTURE3);
      tex = this.#texture();
      gl.texImage2D(gl.TEXTURE_2D, 0, gl.R32F, 256, 3, 0, gl.RED, gl.FLOAT, data);
      if (this.#luts.size > 64) {
        for (const old of this.#luts.values()) gl.deleteTexture(old);
        this.#luts.clear();
      }
      this.#luts.set(key, tex);
    }
    return tex;
  }

  /** The colors of a lookup table as a texture; see `Cube` in the engine. */
  #cube(layer: Layer, size: number): WebGLTexture {
    const gl = this.#gl;
    const list = this.#list(layer.id, PLANE.table);
    const key = list.map((t) => t.gen).join();
    let tex = this.#cubes.get(key);
    if (tex) return tex;
    const colors = new Float32Array(size ** 3 * 3);
    const room = (SIZE * SIZE) / 2;
    for (const t of list) {
      const data = this.engine.bytes(t.ptr, SIZE * SIZE * 4);
      const from = t.x * room;
      for (let i = from; i < Math.min(from + room, size ** 3); i++)
        for (let c = 0; c < 3; c++) colors[i * 3 + c] = (data[(i - from) * 8 + c]! * 256 + data[(i - from) * 8 + 4 + c]!) / 65535;
    }
    gl.activeTexture(gl.TEXTURE4);
    if (this.#cubes.size >= 8) {
      for (const old of this.#cubes.values()) gl.deleteTexture(old);
      this.#cubes.clear();
    }
    tex = gl.createTexture()!;
    gl.bindTexture(gl.TEXTURE_3D, tex);
    // Mixed in the shader, because these cannot be filtered everywhere.
    gl.texParameteri(gl.TEXTURE_3D, gl.TEXTURE_MIN_FILTER, gl.NEAREST);
    gl.texParameteri(gl.TEXTURE_3D, gl.TEXTURE_MAG_FILTER, gl.NEAREST);
    gl.texImage3D(gl.TEXTURE_3D, 0, gl.RGB32F, size, size, size, 0, gl.RGB, gl.FLOAT, colors);
    this.#cubes.set(key, tex);
    return tex;
  }

  /** Draws what is in a group, on top of `start` if there is one, which must not be used afterwards. */
  #group(doc: Doc, parent: number, view: View, keep = true, start: Target | null = null): Target {
    let back = start;
    let key = "";
    // Layers that are clipped to each other are drawn together, so nothing can be reused in between.
    const active = parent === 0 && keep ? doc.layers.find((l) => l.id === doc.layer) : undefined;
    const from = active && (baseOf(doc, active) ?? active).id;
    if (parent === 0 && keep) {
      key = [this.engine.structure, doc.id, from, view.x, view.y, view.scale].join();
      if (this.#below?.key === key) back = this.#copy(this.#below.image);
    }
    let skip = back !== null && !start;
    back ??= this.#take();
    const siblings = doc.layers.filter((l) => l.parent === parent);
    for (const [i, layer] of siblings.entries()) {
      if (baseOf(doc, layer)) continue;
      if (key && layer.id === from) {
        if (!skip) {
          if (this.#below) this.#free.push(this.#below.image);
          this.#below = { key, image: this.#copy(back) };
        }
        skip = false;
      }
      if (skip || !shows(layer)) continue;
      const next = siblings.findIndex((l, j) => j > i && !l.clip);
      const clipped = layer.kind === "adjustment" ? [] : siblings.slice(i + 1, next < 0 ? undefined : next).filter(shows);
      if (!clipped.length) {
        back = this.#layer(doc, layer, view, back);
        continue;
      }
      // Effects lie below everything that is clipped.
      back = this.#effects(layer, view, back);
      let joint = this.#layer(doc, { ...layer, opacity: 1, mode: "normal" }, view, this.#take(), "base");
      for (const l of clipped) joint = this.#layer(doc, l, view, joint, "clipped");
      back = this.#merge(back, joint, null, layer, false);
    }
    return back;
  }

  /** Draws the effects behind a layer onto `back`, which must not be used afterwards, and returns the result. */
  #effects(layer: Layer, view: View, back: Target, clip = false): Target {
    const gl = this.#gl;
    for (const [i, mode] of layer.behind.entries()) {
      let below: Target | undefined;
      if (mode !== "normal") {
        below = back;
        back = this.#copy(below);
      }
      gl.bindFramebuffer(gl.FRAMEBUFFER, back.fbo);
      this.#tiles(layer.id, BEHIND[i]!, layer.x, layer.y, view, { ...layer, mode }, below, 0, clip);
      if (below) this.#free.push(below);
    }
    return back;
  }

  /** Draws a layer onto `back`, which must not be used afterwards, and returns the result. */
  #layer(doc: Doc, layer: Layer, view: View, back: Target, how: "plain" | "base" | "clipped" = "plain"): Target {
    const gl = this.#gl;
    const clip = how === "clipped";
    if (layer.kind === "pixel" || layer.flat) {
      if (how !== "base") back = this.#effects(layer, view, back, clip);
      let below: Target | undefined;
      if (layer.mode !== "normal") {
        below = back;
        back = this.#copy(below);
      }
      gl.bindFramebuffer(gl.FRAMEBUFFER, back.fbo);
      // A face has the fill opacity applied already.
      const fill = layer.face ? 1 : layer.fill;
      this.#tiles(layer.id, planes(layer).at(-1)!, layer.x, layer.y, view, { ...layer, opacity: layer.opacity * fill }, below, 0, clip);
      if (below) this.#free.push(below);
      return back;
    }
    const through = layer.through && how === "plain";
    const source = layer.kind === "group" ? this.#group(doc, layer.id, view, true, through ? this.#copy(back) : null) : null;
    let mask: Target | null = null;
    if (layer.mask && layer.mask_enabled) {
      mask = this.#take(layer.mask_fill / 255);
      this.#tiles(layer.id, PLANE.mask, layer.x, layer.y, view, undefined, undefined, layer.mask_fill);
    }
    return this.#merge(back, source, mask, layer, clip, through);
  }

  /** Puts an image onto `back` with a layer's settings or, without one, the layer's adjustment. */
  #merge(back: Target, source: Target | null, mask: Target | null, layer: Layer, clip: boolean, through = false): Target {
    const gl = this.#gl;
    const a = layer.adjustment;
    const lut = a ? this.#lut(layer) : null;
    const table = a && "lookup" in a ? a.lookup : null;
    const cube = table && this.#cube(layer, table.size);
    const out = this.#target();
    const p = this.#combine;
    gl.useProgram(p.id);
    this.#bind(0, back.tex);
    this.#bind(1, (source ?? back).tex);
    this.#bind(2, (mask ?? back).tex);
    this.#bind(3, lut ?? back.tex);
    for (const [i, name] of ["u_back", "u_source", "u_mask", "u_lut"].entries()) gl.uniform1i(p.at(name), i);
    // Always on a unit of its own, because samplers of different types must not share one.
    gl.uniform1i(p.at("u_cube"), 4);
    if (table) {
      gl.activeTexture(gl.TEXTURE4);
      gl.bindTexture(gl.TEXTURE_3D, cube);
      gl.uniform3fv(p.at("u_low"), table.low);
      gl.uniform3fv(p.at("u_high"), table.high);
    }
    gl.uniform1i(p.at("u_mode"), MODES.indexOf(layer.mode));
    const [kind, params] = a ? adjusting(a) : [0, [0, 0, 0]];
    gl.uniform1i(p.at("u_kind"), kind);
    gl.uniform3f(p.at("u_params"), ...(params as [number, number, number]));
    if (a && "hue_saturation" in a) {
      const { center = 0, width = 360, soft = 30 } = a.hue_saturation;
      gl.uniform3f(p.at("u_range"), center, width, soft);
    }
    const mix = a && mixing(a);
    if (mix) {
      gl.uniformMatrix3fv(p.at("u_matrix"), false, mix[0]);
      gl.uniform3fv(p.at("u_add"), mix[1]);
    }
    gl.uniform1i(p.at("u_stepped"), a && ("threshold" in a || "posterize" in a) ? 1 : 0);
    gl.uniform1i(p.at("u_clip"), clip ? 1 : 0);
    gl.uniform1i(p.at("u_through"), through ? 1 : 0);
    gl.uniform1f(p.at("u_opacity"), layer.opacity);
    gl.uniform1i(p.at("u_masked"), mask ? 1 : 0);
    gl.drawArrays(gl.TRIANGLES, 0, 3);
    for (const t of [back, source, mask]) if (t) this.#free.push(t);
    return out;
  }

  /** After panning by whole pixels, moves the finished image and composites only the exposed strips. */
  #shift(doc: Doc, image: Target, from: View, view: View): Target | null {
    const gl = this.#gl;
    const [w, h] = this.#size as [number, number];
    const [fx, fy] = [(from.x - view.x) * view.scale, (from.y - view.y) * view.scale];
    const [dx, dy] = [Math.round(fx), Math.round(fy)];
    if (Math.abs(fx - dx) > 1e-3 || Math.abs(fy - dy) > 1e-3 || Math.abs(dx) >= w / 2 || Math.abs(dy) >= h / 2) return null;
    const out = this.#target();
    const blit = (source: Target, x: number, y: number, bw: number, bh: number, sx: number, sy: number) => {
      gl.bindFramebuffer(gl.READ_FRAMEBUFFER, source.fbo);
      gl.bindFramebuffer(gl.DRAW_FRAMEBUFFER, out.fbo);
      gl.blitFramebuffer(sx, sy, sx + bw, sy + bh, x, y, x + bw, y + bh, gl.COLOR_BUFFER_BIT, gl.NEAREST);
    };
    const [left, top] = [Math.max(0, dx), Math.max(0, dy)];
    const [kw, kh] = [w - Math.abs(dx), h - Math.abs(dy)];
    blit(image, left, top, kw, kh, left - dx, top - dy);
    const strips = [
      [dx > 0 ? 0 : w + dx, 0, Math.abs(dx), h],
      [left, dy > 0 ? 0 : h + dy, kw, Math.abs(dy)],
    ] as [number, number, number, number][];
    gl.enable(gl.SCISSOR_TEST); // limits every pass, including clears and copies
    for (const [x, y, sw, sh] of strips) {
      if (!sw || !sh) continue;
      gl.scissor(x, y, sw, sh);
      const part = this.#group(doc, 0, view, false);
      blit(part, x, y, sw, sh, x, y);
      this.#free.push(part);
    }
    gl.disable(gl.SCISSOR_TEST);
    return out;
  }

  /** Calls `visit` for every piece in view, plus a margin in tiles, until it returns false. */
  #each(doc: Doc, view: View, lod: Lod, margin: number, visit: (t: Piece, id: number, plane: number) => boolean): boolean {
    const { width: w, height: h } = this.canvas;
    const span = SIZE << Math.max(0, lod);
    const size = span * view.scale;
    const edge = margin * SIZE * view.scale;
    const hidden = new Set<number>();
    const flat = new Set(doc.layers.filter((l) => l.flat).map((l) => l.id));
    // Layers can be listed before the group that holds them, so this repeats until nothing changes.
    for (let n = -1; n !== hidden.size; ) {
      n = hidden.size;
      for (const l of doc.layers) if (!l.visible || l.opacity <= 0 || hidden.has(l.parent) || flat.has(l.parent)) hidden.add(l.id);
    }
    const plane = (id: number, kind: number, x: number, y: number, fill: number) =>
      this.#split(id, kind, lod, fill).every((t) => {
        const px = (t.x * span + x - view.x) * view.scale;
        const py = (t.y * span + y - view.y) * view.scale;
        return px >= w + edge || py >= h + edge || px + size <= -edge || py + size <= -edge || visit(t, id, kind);
      });
    for (const l of doc.layers) {
      if (hidden.has(l.id)) continue;
      if ((l.kind === "pixel" || l.flat) && !planes(l).every((p) => plane(l.id, p, l.x, l.y, 0))) return false;
      if (l.mask && l.mask_enabled && !plane(l.id, PLANE.mask, l.x, l.y, l.mask_fill)) return false;
    }
    return !doc.selection || plane(0, PLANE.selection, 0, 0, 0);
  }

  /** Makes missing textures for about `ms` milliseconds. Returns whether everything is there. */
  #prepare(doc: Doc, view: View, lod: Lod, margin: number, ms: number): boolean {
    const end = performance.now() + ms;
    let made = 0; // at least one per call, or a slow machine would never finish
    this.#gl.activeTexture(this.#gl.TEXTURE0);
    return this.#each(doc, view, lod, margin, (t, id, plane) => {
      const have = this.#textures.get(t.key);
      if (have) have.used = this.#frame;
      else if (made > 0 && performance.now() >= end) return false;
      else {
        this.#upload(t, id, plane, lod);
        made++;
      }
      return true;
    });
  }

  /** A level at which few pieces cover the document. It stays loaded, to have something while zooming. */
  #overview(doc: Doc): Lod {
    return Math.min(COARSEST, Math.max(0, Math.ceil(Math.log2(Math.max(doc.width, doc.height) / 1024))));
  }

  #begin(w: number, h: number): void {
    this.#frame++;
    this.#use(w, h);
    if (this.#version !== this.engine.version) {
      this.#lists.clear();
      this.#pieces.clear();
      this.#version = this.engine.version;
    }
  }

  /** Returns whether it wants to be called again soon, to sharpen the image or upload tiles ahead. */
  draw(doc: Doc | null, view: View, around: [number, number, number], dpr: number, time: number): boolean {
    const gl = this.#gl;
    if (this.lost) return false;
    const { width: w, height: h } = this.canvas;
    if (this.#canvasSize !== `${w}x${h}`) {
      for (const key of [...this.#pools.keys()]) this.#drop(key);
      this.#last = null;
      this.#below = null;
      this.#shown = null;
      this.#canvasSize = `${w}x${h}`;
    }
    this.#begin(w, h);
    if (!doc) {
      this.#shown = null;
      gl.bindFramebuffer(gl.FRAMEBUFFER, null);
      gl.clearColor(...around, 1);
      gl.clear(gl.COLOR_BUFFER_BIT);
      return false;
    }
    const now = performance.now();
    const content = `${this.engine.version},${doc.id}`;
    const shown = this.#shown?.key === content ? this.#shown : null;
    if (shown) {
      const zoomed = shown.view.scale !== view.scale;
      const moved = zoomed || shown.view.x !== view.x || shown.view.y !== view.y;
      const heavy = w * h * doc.layers.filter((l) => l.visible).length > this.reduceAbove;
      if ((zoomed && heavy) || (shown.reduced && moved)) {
        // Use the best level that needs no uploads. Something softer for a moment beats a pause.
        const ready = (l: Lod) => this.#each(doc, view, l, 0, (t) => this.#textures.has(t.key));
        const lod = [lodFor(view.scale), shown.lod, this.#overview(doc)].find(ready) ?? this.#overview(doc);
        this.#lod = lod;
        this.#shown = { key: content, view, lod, reduced: true, settle: now + SETTLE };
        const [rw, rh] = [Math.ceil(w / 2), Math.ceil(h / 2)];
        const half = { ...view, scale: view.scale / 2 };
        this.#use(rw, rh);
        const image = this.#group(doc, 0, half, false);
        const selection = this.#selection(doc, half);
        this.#show(doc, view, around, dpr, time, image, selection, 0.5);
        this.#free.push(image, ...(selection ? [selection] : []));
        this.#evict();
        return true;
      }
      // The reduced image stays on screen until the sharp one can be made without a long pause.
      if (shown.reduced && (now < shown.settle || !this.#prepare(doc, view, lodFor(view.scale), 0, 6))) return true;
    }
    const lod = lodFor(view.scale);
    this.#lod = lod;
    const key = [this.engine.version, doc.id, view.scale].join();
    const last = this.#last;
    if (last?.key !== key || last.view.x !== view.x || last.view.y !== view.y) {
      const image = (last?.key === key && this.#shift(doc, last.image, last.view, view)) || this.#group(doc, 0, view);
      this.#last = { key, view, image, selection: this.#selection(doc, view) };
      if (last) this.#free.push(last.image, ...(last.selection ? [last.selection] : []));
    }
    const { image, selection } = this.#last!;
    this.#show(doc, view, around, dpr, time, image, selection, 1);
    // While the image itself is changing, preparing ahead would be wasted.
    const ready = shown !== null && this.#prepare(doc, view, lod, 1, 3) && this.#prepare(doc, { x: 0, y: 0, scale: 1e-6 }, this.#overview(doc), 0, 3);
    this.#shown = { key: content, view, lod, reduced: false, settle: 0 };
    this.#evict();
    return !ready;
  }

  #selection(doc: Doc, view: View): Target | null {
    if (!doc.selection) return null;
    const t = this.#take();
    this.#tiles(0, PLANE.selection, 0, 0, view);
    return t;
  }

  /** Puts a finished image on the canvas. `shrink` is its size relative to the canvas. */
  #show(doc: Doc, view: View, around: [number, number, number], dpr: number, time: number, image: Target, selection: Target | null, shrink: number): void {
    const gl = this.#gl;
    const { width: w, height: h } = this.canvas;
    const p = this.#present;
    gl.bindFramebuffer(gl.FRAMEBUFFER, null);
    gl.viewport(0, 0, w, h);
    gl.useProgram(p.id);
    this.#bind(0, image.tex);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, shrink < 1 ? gl.LINEAR : gl.NEAREST);
    this.#bind(1, (selection ?? image).tex);
    gl.uniform1i(p.at("u_image"), 0);
    gl.uniform1i(p.at("u_selection"), 1);
    gl.uniform1f(p.at("u_shrink"), shrink);
    gl.uniform4f(p.at("u_view"), view.x, view.y, view.scale, h);
    gl.uniform2f(p.at("u_size"), doc.width, doc.height);
    gl.uniform3f(p.at("u_around"), ...around);
    gl.uniform1f(p.at("u_time"), time);
    gl.uniform1f(p.at("u_dpr"), dpr);
    gl.uniform1i(p.at("u_selected"), selection ? 1 : 0);
    gl.uniform1i(p.at("u_plain"), 0);
    gl.uniform1i(p.at("u_cover"), selection && this.cover ? 1 : 0);
    gl.drawArrays(gl.TRIANGLES, 0, 3);
  }

  #evict(): void {
    if (this.#textures.size < 1024) return;
    for (const [key, t] of this.#textures) {
      if (t.used >= this.#frame - 60) continue;
      this.#gl.deleteTexture(t.tex);
      this.#textures.delete(key);
    }
  }

  /** The composited image over mid-gray at one pixel per document pixel, for checking against the engine. */
  readOverGray(doc: Doc): Uint8Array {
    return this.#read(doc, doc.width, doc.height, 1);
  }

  /** The whole document at another size, over mid-gray, or null while the graphics card is not there. */
  picture(doc: Doc, w: number, h: number): Uint8ClampedArray<ArrayBuffer> | null {
    return this.lost ? null : new Uint8ClampedArray(this.#read(doc, w, h, w / doc.width).buffer);
  }

  #read(doc: Doc, w: number, h: number, scale: number): Uint8Array<ArrayBuffer> {
    const gl = this.#gl;
    this.#begin(w, h);
    this.#lod = lodFor(scale);
    const image = this.#group(doc, 0, { x: 0, y: 0, scale }, false);
    const tex = this.#texture();
    gl.texStorage2D(gl.TEXTURE_2D, 1, gl.RGBA8, w, h);
    const fbo = gl.createFramebuffer();
    gl.bindFramebuffer(gl.FRAMEBUFFER, fbo);
    gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, tex, 0);
    gl.useProgram(this.#present.id);
    this.#bind(0, image.tex);
    this.#bind(1, image.tex);
    gl.uniform1i(this.#present.at("u_image"), 0);
    gl.uniform1i(this.#present.at("u_selection"), 1);
    gl.uniform1i(this.#present.at("u_plain"), 1);
    gl.uniform1f(this.#present.at("u_shrink"), 1);
    gl.drawArrays(gl.TRIANGLES, 0, 3);
    const out = new Uint8Array(w * h * 4);
    gl.readPixels(0, 0, w, h, gl.RGBA, gl.UNSIGNED_BYTE, out);
    gl.deleteFramebuffer(fbo);
    gl.deleteTexture(tex);
    if (this.#canvasSize !== `${w}x${h}`) this.#drop(`${w}x${h}`);
    else this.#free.push(image);
    return out;
  }
}
