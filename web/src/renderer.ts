import { MODES, PLANE, type Doc, type Engine, type Layer, type Tile } from "./engine.ts";
import { COMBINE_FRAGMENT, FULL_VERTEX, PRESENT_FRAGMENT, TILE_FRAGMENT, TILE_VERTEX } from "./shaders.ts";

const SIZE = 256;

/** Document position of the top-left corner, and device pixels per document pixel. */
export interface View {
  x: number;
  y: number;
  scale: number;
}

interface Target {
  fbo: WebGLFramebuffer;
  tex: WebGLTexture;
}

interface Program {
  id: WebGLProgram;
  at: (name: string) => WebGLUniformLocation | null;
}

export class Renderer {
  #gl: WebGL2RenderingContext;
  #tile!: Program;
  #combine!: Program;
  #present!: Program;
  #targets: Target[] = [];
  #free: Target[] = [];
  #size = [0, 0];
  #float = false;
  #textures = new Map<string, { tex: WebGLTexture; used: number }>();
  #luts = new Map<string, WebGLTexture>();
  #lists = new Map<string, Tile[]>();
  #version = -1;
  #frame = 0;
  /** The last finished image, reused while only the selection outline moves. */
  #last: { key: string; view: View; image: Target; selection: Target | null } | null = null;
  /** The layers below the active one, reused while a stroke is painted. */
  #below: { key: string; image: Target } | null = null;
  #blank!: WebGLTexture;
  lost = false;

  constructor(readonly canvas: HTMLCanvasElement, readonly engine: Engine, onRestore: () => void) {
    const gl = canvas.getContext("webgl2", { alpha: false, antialias: false, depth: false, powerPreference: "high-performance" });
    if (!gl) throw new Error("WebStudio needs WebGL2, which this browser does not offer or has turned off.");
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
      this.#targets = [];
      this.#free = [];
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

  #resize(w: number, h: number): void {
    if (this.#size[0] === w && this.#size[1] === h) return;
    const gl = this.#gl;
    for (const t of this.#targets) {
      gl.deleteFramebuffer(t.fbo);
      gl.deleteTexture(t.tex);
    }
    this.#targets = [];
    this.#free = [];
    this.#last = null;
    this.#below = null;
    this.#size = [w, h];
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

  /**
   * Binds a tile's texture. Filtering needs premultiplied color, which loses precision where alpha is
   * low, so it is only used when zoomed out. Otherwise the exact stored color is uploaded.
   */
  #upload(t: Tile, bytes: 1 | 4, exact: boolean): void {
    const gl = this.#gl;
    const key = `${t.gen}${exact ? "e" : "f"}`;
    const hit = this.#textures.get(key);
    if (hit) {
      hit.used = this.#frame;
      gl.bindTexture(gl.TEXTURE_2D, hit.tex);
      return;
    }
    const tex = this.#texture();
    gl.pixelStorei(gl.UNPACK_PREMULTIPLY_ALPHA_WEBGL, bytes === 4 && !exact);
    const [internal, format] = bytes === 4 ? [gl.RGBA8, gl.RGBA] : [gl.R8, gl.RED];
    gl.texImage2D(gl.TEXTURE_2D, 0, internal, SIZE, SIZE, 0, format, gl.UNSIGNED_BYTE, this.engine.bytes(t.ptr, SIZE * SIZE * bytes));
    gl.pixelStorei(gl.UNPACK_PREMULTIPLY_ALPHA_WEBGL, false);
    if (!exact) {
      gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR_MIPMAP_LINEAR);
      gl.generateMipmap(gl.TEXTURE_2D);
    }
    this.#textures.set(key, { tex, used: this.#frame });
  }

  /**
   * Draws the visible tiles of one plane into the bound target. With `layer`, its mask, opacity and
   * blend mode apply; modes other than normal read the image below from `back`.
   */
  #tiles(id: number, plane: number, x: number, y: number, view: View, layer?: Layer, back?: Target): void {
    const gl = this.#gl;
    const p = this.#tile;
    const [w, h] = this.#size as [number, number];
    const exact = view.scale >= 1;
    const mode = layer ? MODES.indexOf(layer.mode) : 0;
    const masked = !!layer?.mask && layer.mask_enabled;
    const masks = masked ? new Map(this.#list(id, PLANE.mask).map((t) => [`${t.x},${t.y}`, t])) : null;
    gl.useProgram(p.id);
    gl.uniform2f(p.at("u_target"), w, h);
    gl.uniform1i(p.at("u_tile"), 0);
    gl.uniform1i(p.at("u_mask"), 1);
    gl.uniform1i(p.at("u_back"), 2);
    gl.uniform1i(p.at("u_mode"), mode);
    gl.uniform1i(p.at("u_straight"), exact && plane === PLANE.pixels ? 1 : 0);
    this.#bind(1, this.#blank);
    this.#bind(2, back?.tex ?? this.#blank);
    if (layer && mode === 0) gl.enable(gl.BLEND);
    const size = SIZE * view.scale;
    for (const t of this.#list(id, plane)) {
      const px = (t.x * SIZE + x - view.x) * view.scale;
      const py = (t.y * SIZE + y - view.y) * view.scale;
      if (px >= w || py >= h || px + size <= 0 || py + size <= 0) continue;
      const mask = masks?.get(`${t.x},${t.y}`);
      if (mask) {
        gl.activeTexture(gl.TEXTURE1);
        this.#upload(mask, 1, exact);
      }
      gl.uniform1i(p.at("u_masked"), mask ? 1 : 0);
      gl.uniform1f(p.at("u_opacity"), (layer?.opacity ?? 1) * (masked && !mask ? layer!.mask_fill / 255 : 1));
      gl.activeTexture(gl.TEXTURE0);
      this.#upload(t, plane === PLANE.pixels ? 4 : 1, exact);
      gl.uniform3f(p.at("u_quad"), px, py, size);
      gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4);
    }
    gl.disable(gl.BLEND);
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
      const data = this.engine.lut(layer.id);
      gl.activeTexture(gl.TEXTURE3);
      tex = this.#texture();
      gl.texImage2D(gl.TEXTURE_2D, 0, gl.R8, 256, 1, 0, gl.RED, gl.UNSIGNED_BYTE, data);
      if (this.#luts.size > 64) {
        for (const old of this.#luts.values()) gl.deleteTexture(old);
        this.#luts.clear();
      }
      this.#luts.set(key, tex);
    }
    return tex;
  }

  #group(doc: Doc, parent: number, view: View, keep = true): Target {
    const gl = this.#gl;
    let back: Target | null = null;
    let key = "";
    if (parent === 0 && keep) {
      key = [this.engine.structure, doc.id, doc.layer, view.x, view.y, view.scale].join();
      if (this.#below?.key === key) back = this.#copy(this.#below.image);
    }
    let skip = back !== null;
    back ??= this.#take();
    for (const layer of doc.layers) {
      if (layer.parent !== parent) continue;
      if (key && layer.id === doc.layer) {
        if (!skip) {
          if (this.#below) this.#free.push(this.#below.image);
          this.#below = { key, image: this.#copy(back) };
        }
        skip = false;
      }
      if (skip || !layer.visible || layer.opacity <= 0) continue;
      const masked = layer.mask && layer.mask_enabled;
      if (layer.kind === "pixel") {
        let below: Target | undefined;
        if (layer.mode !== "normal") {
          below = back;
          back = this.#copy(below);
        }
        gl.bindFramebuffer(gl.FRAMEBUFFER, back.fbo);
        this.#tiles(layer.id, PLANE.pixels, layer.x, layer.y, view, layer, below);
        if (below) this.#free.push(below);
        continue;
      }
      const source: Target | null = layer.kind === "group" ? this.#group(doc, layer.id, view) : null;
      let mask: Target | null = null;
      if (masked) {
        mask = this.#take(layer.mask_fill / 255);
        this.#tiles(layer.id, PLANE.mask, layer.x, layer.y, view);
      }
      const a = layer.adjustment;
      const lut = a ? this.#lut(layer) : null;
      const out = this.#target();
      const p = this.#combine;
      gl.useProgram(p.id);
      this.#bind(0, back.tex);
      this.#bind(1, (source ?? back).tex);
      this.#bind(2, (mask ?? back).tex);
      this.#bind(3, lut ?? back.tex);
      for (const [i, name] of ["u_back", "u_source", "u_mask", "u_lut"].entries()) gl.uniform1i(p.at(name), i);
      gl.uniform1i(p.at("u_mode"), MODES.indexOf(layer.mode));
      gl.uniform1i(p.at("u_kind"), a ? ("hue_saturation" in a ? 2 : 1) : 0);
      gl.uniform1f(p.at("u_opacity"), layer.opacity);
      gl.uniform1i(p.at("u_masked"), masked ? 1 : 0);
      if (a && "hue_saturation" in a) {
        const h = a.hue_saturation;
        gl.uniform3f(p.at("u_hsl"), h.hue, h.saturation, h.lightness);
      }
      gl.drawArrays(gl.TRIANGLES, 0, 3);
      for (const t of [back, source, mask]) if (t) this.#free.push(t);
      back = out;
    }
    return back;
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

  #begin(w: number, h: number): void {
    this.#frame++;
    this.#resize(w, h);
    if (this.#version !== this.engine.version) {
      this.#lists.clear();
      this.#version = this.engine.version;
    }
  }

  draw(doc: Doc | null, view: View, around: [number, number, number], dpr: number, time: number): void {
    const gl = this.#gl;
    if (this.lost) return;
    const { width: w, height: h } = this.canvas;
    this.#begin(w, h);
    if (!doc) {
      gl.bindFramebuffer(gl.FRAMEBUFFER, null);
      gl.clearColor(...around, 1);
      gl.clear(gl.COLOR_BUFFER_BIT);
      return;
    }
    const key = [this.engine.version, doc.id, view.scale].join();
    const last = this.#last;
    if (last?.key !== key || last.view.x !== view.x || last.view.y !== view.y) {
      const selected = (): Target | null => {
        if (!doc.selection) return null;
        const t = this.#take();
        this.#tiles(0, PLANE.selection, 0, 0, view);
        return t;
      };
      const image = (last?.key === key && this.#shift(doc, last.image, last.view, view)) || this.#group(doc, 0, view);
      this.#last = { key, view, image, selection: selected() };
      if (last) this.#free.push(last.image, ...(last.selection ? [last.selection] : []));
    }
    const { image, selection } = this.#last!;
    const p = this.#present;
    gl.bindFramebuffer(gl.FRAMEBUFFER, null);
    gl.viewport(0, 0, w, h);
    gl.useProgram(p.id);
    this.#bind(0, image.tex);
    this.#bind(1, (selection ?? image).tex);
    gl.uniform1i(p.at("u_image"), 0);
    gl.uniform1i(p.at("u_selection"), 1);
    gl.uniform4f(p.at("u_view"), view.x, view.y, view.scale, h);
    gl.uniform2f(p.at("u_size"), doc.width, doc.height);
    gl.uniform3f(p.at("u_around"), ...around);
    gl.uniform1f(p.at("u_time"), time);
    gl.uniform1f(p.at("u_dpr"), dpr);
    gl.uniform1i(p.at("u_selected"), selection ? 1 : 0);
    gl.uniform1i(p.at("u_plain"), 0);
    gl.drawArrays(gl.TRIANGLES, 0, 3);
    this.#evict();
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
    const gl = this.#gl;
    this.#begin(doc.width, doc.height);
    const image = this.#group(doc, 0, { x: 0, y: 0, scale: 1 });
    const tex = this.#texture();
    gl.texStorage2D(gl.TEXTURE_2D, 1, gl.RGBA8, doc.width, doc.height);
    const fbo = gl.createFramebuffer();
    gl.bindFramebuffer(gl.FRAMEBUFFER, fbo);
    gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, tex, 0);
    gl.useProgram(this.#present.id);
    this.#bind(0, image.tex);
    this.#bind(1, image.tex);
    gl.uniform1i(this.#present.at("u_image"), 0);
    gl.uniform1i(this.#present.at("u_selection"), 1);
    gl.uniform1i(this.#present.at("u_plain"), 1);
    gl.drawArrays(gl.TRIANGLES, 0, 3);
    const out = new Uint8Array(doc.width * doc.height * 4);
    gl.readPixels(0, 0, doc.width, doc.height, gl.RGBA, gl.UNSIGNED_BYTE, out);
    gl.deleteFramebuffer(fbo);
    gl.deleteTexture(tex);
    this.#free.push(image);
    return out;
  }
}
