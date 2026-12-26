/** Decoding and encoding with the browser's own codecs. */
import type { Engine } from "./engine.ts";
import { tr } from "./i18n.ts";

export type ImageType = "png" | "jpeg" | "webp";

export interface Pixels {
  data: Uint8Array<ArrayBuffer>;
  width: number;
  height: number;
}

/** Returns upright, sRGB, straight-alpha pixels. */
export async function decode(blob: Blob): Promise<Pixels> {
  let bitmap: ImageBitmap;
  try {
    bitmap = await createImageBitmap(blob, { premultiplyAlpha: "none", colorSpaceConversion: "default", imageOrientation: "from-image" });
  } catch {
    throw new Error(tr("This image is damaged or incomplete."));
  }
  try {
    return readExact(bitmap) ?? readCanvas(bitmap);
  } finally {
    bitmap.close();
  }
}

/** Reads through a framebuffer, because a 2D canvas changes the color of semi-transparent pixels. */
function readExact(bitmap: ImageBitmap): Pixels | null {
  const { width, height } = bitmap;
  const gl = new OffscreenCanvas(1, 1).getContext("webgl2");
  if (!gl) return null;
  try {
    if (Math.max(width, height) > gl.getParameter(gl.MAX_TEXTURE_SIZE)) return null;
    gl.pixelStorei(gl.UNPACK_PREMULTIPLY_ALPHA_WEBGL, false);
    gl.pixelStorei(gl.UNPACK_COLORSPACE_CONVERSION_WEBGL, gl.NONE);
    gl.bindTexture(gl.TEXTURE_2D, gl.createTexture());
    gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA8, gl.RGBA, gl.UNSIGNED_BYTE, bitmap);
    gl.bindFramebuffer(gl.FRAMEBUFFER, gl.createFramebuffer());
    gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, gl.getParameter(gl.TEXTURE_BINDING_2D), 0);
    if (gl.checkFramebufferStatus(gl.FRAMEBUFFER) !== gl.FRAMEBUFFER_COMPLETE) return null;
    const data = new Uint8Array(width * height * 4);
    gl.readPixels(0, 0, width, height, gl.RGBA, gl.UNSIGNED_BYTE, data);
    return gl.getError() === gl.NO_ERROR ? { data, width, height } : null;
  } finally {
    gl.getExtension("WEBGL_lose_context")?.loseContext();
  }
}

function readCanvas(bitmap: ImageBitmap): Pixels {
  const { width, height } = bitmap;
  const ctx = new OffscreenCanvas(width, height).getContext("2d");
  if (!ctx) throw new Error(tr("There is not enough memory to open this image."));
  ctx.drawImage(bitmap, 0, 0);
  return { data: new Uint8Array(ctx.getImageData(0, 0, width, height).data.buffer), width, height };
}

const writable = new Map<string, Promise<boolean>>();
/** Whether the browser can write a kind of file. Browsers answer with a PNG file where they cannot. */
export function canWrite(type: string): Promise<boolean> {
  let known = writable.get(type);
  if (!known) {
    const canvas = new OffscreenCanvas(1, 1);
    canvas.getContext("2d");
    writable.set(type, (known = canvas.convertToBlob({ type }).then((b) => b.type === type, () => false)));
  }
  return known;
}

export async function encode(px: Uint8ClampedArray<ArrayBuffer>, width: number, height: number, type: string, quality: number): Promise<Blob> {
  const canvas = new OffscreenCanvas(width, height);
  const ctx = canvas.getContext("2d");
  if (!ctx) throw new Error(tr("There is not enough memory to export this image."));
  ctx.putImageData(new ImageData(px, width, height), 0, 0);
  const blob = await canvas.convertToBlob({ type, quality });
  if (blob.type !== type) throw new Error(tr("This browser cannot write that format. Choose PNG or JPEG."));
  return blob;
}

/** Flattens the active document into an image file. */
export async function encodeDocument(engine: Engine, doc: { width: number; height: number }, type: ImageType,
  { scale = 1, quality = 0.9, fill = [255, 255, 255], progress }: { scale?: number; quality?: number; fill?: readonly number[]; progress?: (part: number) => void } = {}): Promise<Blob> {
  if (type === "png") return new Blob([await engine.job("png", { scale, progress, bits: 16 })], { type: "image/png" });
  // JPEG has no transparency.
  const px = await engine.job("rgba", { scale, progress, ...(type === "jpeg" ? { fill } : {}) });
  const [w, h] = [doc.width, doc.height].map((v) => Math.max(1, Math.round(v * scale))) as [number, number];
  return encode(new Uint8ClampedArray(px.buffer), w, h, `image/${type}`, quality);
}
