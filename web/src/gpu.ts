/** GPU preview for FilmFool, FigFool, and TextureFool. WebGPU is used when the browser offers it. WebGL2 stays required. */

export type GpuKind = "webgpu" | "webgl2" | "none";
type Surface = HTMLCanvasElement | OffscreenCanvas;
export type Rect = { x: number; y: number; w: number; h: number; color: [number, number, number, number] };

export function gpuKind(env?: { navigator?: { gpu?: unknown }; webgl2?: boolean }): GpuKind {
  if (env) {
    if (env.navigator?.gpu) return "webgpu";
    return env.webgl2 ? "webgl2" : "none";
  }
  if (typeof navigator !== "undefined" && "gpu" in navigator && (navigator as Navigator & { gpu?: unknown }).gpu) return "webgpu";
  try {
    if (typeof document !== "undefined" && document.createElement("canvas").getContext("webgl2")) return "webgl2";
  } catch { /* headless hosts may lack a canvas */ }
  return "none";
}

const BLIT_VS = "#version 300 es\nin vec2 p;out vec2 uv;void main(){uv=p*0.5+0.5;gl_Position=vec4(p,0,1);}";
const BLIT_FS = "#version 300 es\nprecision mediump float;in vec2 uv;uniform sampler2D t;uniform float exposure;uniform float opacity;uniform float empty;out vec4 c;void main(){vec4 s=texture(t,vec2(uv.x,1.0-uv.y));s.rgb*=pow(2.0,exposure);vec3 rgb=s.a<0.05&&empty>0.5?vec3(0.71):s.rgb;c=vec4(rgb,max(s.a,empty)*opacity);}";
const RECT_VS = "#version 300 es\nin vec2 p;void main(){gl_Position=vec4(p,0,1);}";
const RECT_FS = "#version 300 es\nprecision mediump float;uniform vec4 c;out vec4 o;void main(){o=c;}";
const MESH_VS = `#version 300 es
in vec3 p; in vec2 t; uniform float yaw; uniform float pitch; out vec2 uv; out float light;
void main(){
  uv = t;
  float cy = cos(yaw), sy = sin(yaw), cp = cos(pitch), sp = sin(pitch);
  vec3 r = vec3(cy * p.x + sy * p.z, p.y, -sy * p.x + cy * p.z);
  vec3 q = vec3(r.x, cp * r.y - sp * r.z, sp * r.y + cp * r.z);
  light = 0.45 + 0.55 * max(0.0, q.z);
  gl_Position = vec4(q.x * 0.42, q.y * 0.42, -q.z * 0.2, 1.0);
}`;
const MESH_FS = `#version 300 es
precision mediump float; in vec2 uv; in float light; uniform sampler2D s; out vec4 c;
void main(){ vec4 t=texture(s,uv); vec3 base = t.a < 0.05 ? vec3(0.42,0.45,0.48) : t.rgb; c = vec4(base * light, 1.0); }`;

const WGSL_BLIT = `
struct VOut { @builtin(position) pos: vec4f, @location(0) uv: vec2f }
@vertex fn vs(@builtin(vertex_index) i: u32) -> VOut {
  var p = array<vec2f, 4>(vec2f(-1.0, -1.0), vec2f(1.0, -1.0), vec2f(-1.0, 1.0), vec2f(1.0, 1.0));
  var o: VOut;
  o.pos = vec4f(p[i], 0.0, 1.0);
  o.uv = vec2f(p[i].x * 0.5 + 0.5, 0.5 - p[i].y * 0.5);
  return o;
}
@group(0) @binding(0) var s: sampler;
@group(0) @binding(1) var t: texture_2d<f32>;
@fragment fn fs(v: VOut) -> @location(0) vec4f { return textureSample(t, s, v.uv); }
`;

const WGSL_RECT = `
struct VOut { @builtin(position) pos: vec4f, @location(0) color: vec4f }
@vertex fn vs(@location(0) p: vec2f, @location(1) color: vec4f) -> VOut {
  var o: VOut;
  o.pos = vec4f(p, 0.0, 1.0);
  o.color = color;
  return o;
}
@fragment fn fs(v: VOut) -> @location(0) vec4f { return v.color; }
`;

const WGSL_MESH = `
struct U { yaw: f32, pitch: f32 }
@group(0) @binding(0) var<uniform> u: U;
@group(0) @binding(1) var s: sampler;
@group(0) @binding(2) var t: texture_2d<f32>;
struct VOut { @builtin(position) pos: vec4f, @location(0) uv: vec2f, @location(1) light: f32 }
@vertex fn vs(@location(0) p: vec3f, @location(1) uv: vec2f) -> VOut {
  let cy = cos(u.yaw); let sy = sin(u.yaw); let cp = cos(u.pitch); let sp = sin(u.pitch);
  let r = vec3f(cy * p.x + sy * p.z, p.y, -sy * p.x + cy * p.z);
  let q = vec3f(r.x, cp * r.y - sp * r.z, sp * r.y + cp * r.z);
  var o: VOut;
  o.uv = uv;
  o.light = 0.45 + 0.55 * max(0.0, q.z);
  o.pos = vec4f(q.x * 0.42, q.y * 0.42, -q.z * 0.2, 1.0);
  return o;
}
@fragment fn fs(v: VOut) -> @location(0) vec4f {
  let t = textureSample(t, s, v.uv);
  let base = select(t.rgb, vec3f(0.42, 0.45, 0.48), t.a < 0.05);
  return vec4f(base * v.light, 1.0);
}
`;

export class GpuCanvas {
  kind: GpuKind = "none";
  #canvas: Surface;
  #gl: WebGL2RenderingContext | null = null;
  #gpu: GPUCanvasContext | null = null;
  #device: GPUDevice | null = null;
  #format: GPUTextureFormat | null = null;
  #blit: WebGLProgram | null = null;
  #rect: WebGLProgram | null = null;
  #mesh: WebGLProgram | null = null;
  #quad: WebGLBuffer | null = null;
  #tex: WebGLTexture | null = null;
  #meshBuf: WebGLBuffer | null = null;
  #pipe: GPURenderPipeline | null = null;
  #rectPipe: GPURenderPipeline | null = null;
  #meshPipe: GPURenderPipeline | null = null;
  #ready: Promise<void>;

  constructor(canvas: Surface) {
    this.#canvas = canvas;
    this.#ready = this.#init();
  }

  ready(): Promise<void> {
    return this.#ready;
  }

  async #init(): Promise<void> {
    if (gpuKind() === "webgpu") {
      try {
        await this.#initGpu();
        return;
      } catch { /* WebGL2 remains the required path */ }
    }
    this.#initGl();
  }

  async #initGpu(): Promise<void> {
    const gpu = (navigator as Navigator & { gpu: GPU }).gpu;
    const adapter = await gpu.requestAdapter({ powerPreference: "high-performance" });
    if (!adapter) throw new Error("no adapter");
    const device = await adapter.requestDevice();
    const ctx = this.#canvas.getContext("webgpu") as GPUCanvasContext | null;
    if (!ctx) throw new Error("no webgpu context");
    const format = gpu.getPreferredCanvasFormat();
    ctx.configure({ device, format, alphaMode: "opaque", usage: GPUTextureUsage.RENDER_ATTACHMENT | GPUTextureUsage.COPY_SRC });
    const blit = device.createShaderModule({ code: WGSL_BLIT });
    const rect = device.createShaderModule({ code: WGSL_RECT });
    const mesh = device.createShaderModule({ code: WGSL_MESH });
    this.#pipe = device.createRenderPipeline({
      layout: "auto",
      vertex: { module: blit, entryPoint: "vs" },
      fragment: { module: blit, entryPoint: "fs", targets: [{ format }] },
      primitive: { topology: "triangle-strip" },
    });
    this.#rectPipe = device.createRenderPipeline({
      layout: "auto",
      vertex: {
        module: rect,
        entryPoint: "vs",
        buffers: [{ arrayStride: 24, attributes: [{ shaderLocation: 0, offset: 0, format: "float32x2" }, { shaderLocation: 1, offset: 8, format: "float32x4" }] }],
      },
      fragment: { module: rect, entryPoint: "fs", targets: [{ format }] },
      primitive: { topology: "triangle-list" },
    });
    this.#meshPipe = device.createRenderPipeline({
      layout: "auto",
      vertex: {
        module: mesh,
        entryPoint: "vs",
        buffers: [{ arrayStride: 20, attributes: [{ shaderLocation: 0, offset: 0, format: "float32x3" }, { shaderLocation: 1, offset: 12, format: "float32x2" }] }],
      },
      fragment: { module: mesh, entryPoint: "fs", targets: [{ format }] },
      primitive: { topology: "triangle-list" },
      depthStencil: { format: "depth24plus", depthWriteEnabled: true, depthCompare: "less" },
    });
    this.#gpu = ctx;
    this.#device = device;
    this.#format = format;
    this.kind = "webgpu";
  }

  #initGl(): void {
    const gl = this.#canvas.getContext("webgl2", { alpha: false, antialias: false, preserveDrawingBuffer: true, powerPreference: "high-performance" }) as WebGL2RenderingContext | null;
    if (!gl) {
      this.kind = "none";
      return;
    }
    this.#gl = gl;
    this.#blit = this.#program(gl, BLIT_VS, BLIT_FS);
    this.#rect = this.#program(gl, RECT_VS, RECT_FS);
    this.#mesh = this.#program(gl, MESH_VS, MESH_FS);
    this.#quad = gl.createBuffer();
    gl.bindBuffer(gl.ARRAY_BUFFER, this.#quad);
    gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([-1, -1, 1, -1, -1, 1, 1, 1]), gl.STATIC_DRAW);
    this.#tex = gl.createTexture();
    this.kind = "webgl2";
  }

  #program(gl: WebGL2RenderingContext, vs: string, fs: string): WebGLProgram {
    const v = gl.createShader(gl.VERTEX_SHADER)!;
    gl.shaderSource(v, vs);
    gl.compileShader(v);
    const f = gl.createShader(gl.FRAGMENT_SHADER)!;
    gl.shaderSource(f, fs);
    gl.compileShader(f);
    const p = gl.createProgram()!;
    gl.attachShader(p, v);
    gl.attachShader(p, f);
    gl.bindAttribLocation(p, 0, "p");
    gl.bindAttribLocation(p, 1, "t");
    gl.linkProgram(p);
    return p;
  }

  resize(width: number, height: number): void {
    if (this.#canvas.width !== width) this.#canvas.width = width;
    if (this.#canvas.height !== height) this.#canvas.height = height;
    if (this.#gpu && this.#device && this.#format) {
      this.#gpu.configure({ device: this.#device, format: this.#format, alphaMode: "opaque", usage: GPUTextureUsage.RENDER_ATTACHMENT | GPUTextureUsage.COPY_SRC });
    }
  }

  blit(pixels: Uint8Array, width: number, height: number, grade: { exposure?: number; opacity?: number; empty?: boolean } = {}): void {
    this.resize(width, height);
    if (this.kind === "webgpu") {
      this.#blitGpu(pixels, width, height);
      return;
    }
    const gl = this.#gl;
    if (!gl || !this.#blit || !this.#tex || !this.#quad) return;
    gl.bindTexture(gl.TEXTURE_2D, this.#tex);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.NEAREST);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.NEAREST);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
    gl.pixelStorei(gl.UNPACK_ALIGNMENT, 1);
    gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, width, height, 0, gl.RGBA, gl.UNSIGNED_BYTE, pixels);
    gl.useProgram(this.#blit);
    gl.bindBuffer(gl.ARRAY_BUFFER, this.#quad);
    gl.enableVertexAttribArray(0);
    gl.vertexAttribPointer(0, 2, gl.FLOAT, false, 0, 0);
    gl.uniform1i(gl.getUniformLocation(this.#blit, "t"), 0);
    gl.uniform1f(gl.getUniformLocation(this.#blit, "exposure"), grade.exposure ?? 0);
    gl.uniform1f(gl.getUniformLocation(this.#blit, "opacity"), grade.opacity ?? 1);
    gl.uniform1f(gl.getUniformLocation(this.#blit, "empty"), grade.empty ? 1 : 0);
    gl.viewport(0, 0, width, height);
    gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4);
  }

  #blitGpu(pixels: Uint8Array, width: number, height: number): void {
    const device = this.#device, ctx = this.#gpu, pipe = this.#pipe;
    if (!device || !ctx || !pipe) return;
    const texture = device.createTexture({ size: [width, height], format: "rgba8unorm", usage: GPUTextureUsage.TEXTURE_BINDING | GPUTextureUsage.COPY_DST });
    device.queue.writeTexture({ texture }, pixels, { bytesPerRow: width * 4 }, [width, height]);
    const bind = device.createBindGroup({
      layout: pipe.getBindGroupLayout(0),
      entries: [
        { binding: 0, resource: device.createSampler({ magFilter: "nearest", minFilter: "nearest" }) },
        { binding: 1, resource: texture.createView() },
      ],
    });
    const encoder = device.createCommandEncoder();
    const pass = encoder.beginRenderPass({ colorAttachments: [{ view: ctx.getCurrentTexture().createView(), loadOp: "clear", storeOp: "store", clearValue: { r: 0, g: 0, b: 0, a: 1 } }] });
    pass.setPipeline(pipe);
    pass.setBindGroup(0, bind);
    pass.draw(4);
    pass.end();
    device.queue.submit([encoder.finish()]);
  }

  rects(width: number, height: number, items: Rect[], clear: [number, number, number, number]): void {
    this.resize(width, height);
    if (this.kind === "webgpu") {
      this.#rectsGpu(width, height, items, clear);
      return;
    }
    const gl = this.#gl;
    if (!gl || !this.#rect) return;
    gl.viewport(0, 0, width, height);
    gl.clearColor(clear[0], clear[1], clear[2], clear[3]);
    gl.clear(gl.COLOR_BUFFER_BIT);
    gl.useProgram(this.#rect);
    const buf = gl.createBuffer();
    gl.bindBuffer(gl.ARRAY_BUFFER, buf);
    gl.enableVertexAttribArray(0);
    gl.vertexAttribPointer(0, 2, gl.FLOAT, false, 0, 0);
    const loc = gl.getUniformLocation(this.#rect, "c");
    for (const item of items) {
      const x0 = (item.x / width) * 2 - 1;
      const y0 = 1 - (item.y / height) * 2;
      const x1 = ((item.x + item.w) / width) * 2 - 1;
      const y1 = 1 - ((item.y + item.h) / height) * 2;
      gl.uniform4f(loc, item.color[0], item.color[1], item.color[2], item.color[3]);
      gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([x0, y0, x1, y0, x0, y1, x1, y1]), gl.STREAM_DRAW);
      gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4);
    }
  }

  #rectsGpu(width: number, height: number, items: Rect[], clear: [number, number, number, number]): void {
    const device = this.#device, ctx = this.#gpu, pipe = this.#rectPipe;
    if (!device || !ctx || !pipe) return;
    const data: number[] = [];
    for (const item of items) {
      const x0 = (item.x / width) * 2 - 1;
      const y0 = 1 - (item.y / height) * 2;
      const x1 = ((item.x + item.w) / width) * 2 - 1;
      const y1 = 1 - ((item.y + item.h) / height) * 2;
      const c = item.color;
      data.push(x0, y0, ...c, x1, y0, ...c, x0, y1, ...c, x1, y0, ...c, x1, y1, ...c, x0, y1, ...c);
    }
    const buf = device.createBuffer({ size: Math.max(24, data.length * 4), usage: GPUBufferUsage.VERTEX | GPUBufferUsage.COPY_DST });
    if (data.length) device.queue.writeBuffer(buf, 0, new Float32Array(data));
    const encoder = device.createCommandEncoder();
    const pass = encoder.beginRenderPass({ colorAttachments: [{ view: ctx.getCurrentTexture().createView(), loadOp: "clear", storeOp: "store", clearValue: { r: clear[0], g: clear[1], b: clear[2], a: clear[3] } }] });
    pass.setPipeline(pipe);
    if (data.length) {
      pass.setVertexBuffer(0, buf);
      pass.draw(items.length * 6);
    }
    pass.end();
    device.queue.submit([encoder.finish()]);
  }

  mesh(pixels: Uint8Array, tw: number, th: number, yaw: number, pitch: number): void {
    if (this.kind === "webgpu") {
      this.#meshGpu(pixels, tw, th, yaw, pitch);
      return;
    }
    const gl = this.#gl;
    if (!gl || !this.#mesh || !this.#tex) return;
    gl.bindTexture(gl.TEXTURE_2D, this.#tex);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.LINEAR);
    gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, tw, th, 0, gl.RGBA, gl.UNSIGNED_BYTE, pixels);
    if (!this.#meshBuf) {
      this.#meshBuf = gl.createBuffer();
      gl.bindBuffer(gl.ARRAY_BUFFER, this.#meshBuf);
      gl.bufferData(gl.ARRAY_BUFFER, meshVerts(), gl.STATIC_DRAW);
    }
    gl.useProgram(this.#mesh);
    gl.bindBuffer(gl.ARRAY_BUFFER, this.#meshBuf);
    gl.enableVertexAttribArray(0);
    gl.vertexAttribPointer(0, 3, gl.FLOAT, false, 20, 0);
    gl.enableVertexAttribArray(1);
    gl.vertexAttribPointer(1, 2, gl.FLOAT, false, 20, 12);
    gl.uniform1f(gl.getUniformLocation(this.#mesh, "yaw"), yaw);
    gl.uniform1f(gl.getUniformLocation(this.#mesh, "pitch"), pitch);
    gl.viewport(0, 0, this.#canvas.width, this.#canvas.height);
    gl.enable(gl.DEPTH_TEST);
    gl.clearColor(0.08, 0.09, 0.1, 1);
    gl.clear(gl.COLOR_BUFFER_BIT | gl.DEPTH_BUFFER_BIT);
    gl.drawArrays(gl.TRIANGLES, 0, 36);
  }

  #meshGpu(pixels: Uint8Array, tw: number, th: number, yaw: number, pitch: number): void {
    const device = this.#device, ctx = this.#gpu, pipe = this.#meshPipe;
    if (!device || !ctx || !pipe) return;
    const texture = device.createTexture({ size: [tw, th], format: "rgba8unorm", usage: GPUTextureUsage.TEXTURE_BINDING | GPUTextureUsage.COPY_DST });
    device.queue.writeTexture({ texture }, pixels, { bytesPerRow: tw * 4 }, [tw, th]);
    const uni = device.createBuffer({ size: 8, usage: GPUBufferUsage.UNIFORM | GPUBufferUsage.COPY_DST });
    device.queue.writeBuffer(uni, 0, new Float32Array([yaw, pitch]));
    const verts = device.createBuffer({ size: meshVerts().byteLength, usage: GPUBufferUsage.VERTEX | GPUBufferUsage.COPY_DST });
    device.queue.writeBuffer(verts, 0, meshVerts());
    const depth = device.createTexture({ size: [this.#canvas.width, this.#canvas.height], format: "depth24plus", usage: GPUTextureUsage.RENDER_ATTACHMENT });
    const bind = device.createBindGroup({
      layout: pipe.getBindGroupLayout(0),
      entries: [
        { binding: 0, resource: { buffer: uni } },
        { binding: 1, resource: device.createSampler({ magFilter: "linear", minFilter: "linear" }) },
        { binding: 2, resource: texture.createView() },
      ],
    });
    const encoder = device.createCommandEncoder();
    const pass = encoder.beginRenderPass({
      colorAttachments: [{ view: ctx.getCurrentTexture().createView(), loadOp: "clear", storeOp: "store", clearValue: { r: 0.08, g: 0.09, b: 0.1, a: 1 } }],
      depthStencilAttachment: { view: depth.createView(), depthClearValue: 1, depthLoadOp: "clear", depthStoreOp: "store" },
    });
    pass.setPipeline(pipe);
    pass.setBindGroup(0, bind);
    pass.setVertexBuffer(0, verts);
    pass.draw(36);
    pass.end();
    device.queue.submit([encoder.finish()]);
  }

  async read(): Promise<Uint8Array> {
    const w = this.#canvas.width, h = this.#canvas.height;
    if (this.kind === "webgpu" && this.#device && this.#gpu) {
      const bytesPerRow = Math.ceil((w * 4) / 256) * 256;
      const buf = this.#device.createBuffer({ size: bytesPerRow * h, usage: GPUBufferUsage.COPY_DST | GPUBufferUsage.MAP_READ });
      const encoder = this.#device.createCommandEncoder();
      encoder.copyTextureToBuffer({ texture: this.#gpu.getCurrentTexture() }, { buffer: buf, bytesPerRow }, [w, h]);
      this.#device.queue.submit([encoder.finish()]);
      await buf.mapAsync(GPUMapMode.READ);
      const src = new Uint8Array(buf.getMappedRange());
      const out = new Uint8Array(w * h * 4);
      for (let y = 0; y < h; y++) out.set(src.subarray(y * bytesPerRow, y * bytesPerRow + w * 4), y * w * 4);
      buf.unmap();
      return out;
    }
    const out = new Uint8Array(w * h * 4);
    const gl = this.#gl;
    if (!gl) return out;
    const raw = new Uint8Array(w * h * 4);
    gl.readPixels(0, 0, w, h, gl.RGBA, gl.UNSIGNED_BYTE, raw);
    for (let y = 0; y < h; y++) out.set(raw.subarray((h - 1 - y) * w * 4, (h - y) * w * 4), y * w * 4);
    return out;
  }
}

function meshVerts(): Float32Array {
  const faces: number[][] = [
    [-1, -1, 1, 1, -1, 1, 1, 1, 1, -1, 1, 1],
    [1, -1, -1, -1, -1, -1, -1, 1, -1, 1, 1, -1],
    [-1, -1, -1, -1, -1, 1, -1, 1, 1, -1, 1, -1],
    [1, -1, 1, 1, -1, -1, 1, 1, -1, 1, 1, 1],
    [-1, 1, 1, 1, 1, 1, 1, 1, -1, -1, 1, -1],
    [-1, -1, -1, 1, -1, -1, 1, -1, 1, -1, -1, 1],
  ];
  const data: number[] = [];
  for (const f of faces) {
    const q = [[f[0]!, f[1]!, f[2]!, 0, 1], [f[3]!, f[4]!, f[5]!, 1, 1], [f[6]!, f[7]!, f[8]!, 1, 0], [f[0]!, f[1]!, f[2]!, 0, 1], [f[6]!, f[7]!, f[8]!, 1, 0], [f[9]!, f[10]!, f[11]!, 0, 0]];
    for (const v of q) data.push(...v);
  }
  return new Float32Array(data);
}

const views = new WeakMap<Surface, GpuCanvas>();

export function viewOf(canvas: Surface): GpuCanvas {
  let view = views.get(canvas);
  if (!view) {
    view = new GpuCanvas(canvas);
    views.set(canvas, view);
  }
  return view;
}

export async function offscreen(width: number, height: number): Promise<GpuCanvas> {
  const canvas = typeof OffscreenCanvas === "function" ? new OffscreenCanvas(width, height) : Object.assign(document.createElement("canvas"), { width, height });
  const view = new GpuCanvas(canvas);
  await view.ready();
  return view;
}
