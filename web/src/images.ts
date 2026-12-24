/** Decoding and encoding with the browser's own codecs. */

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
    throw new Error("This image is damaged or incomplete.");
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
  if (!ctx) throw new Error("There is not enough memory to open this image.");
  ctx.drawImage(bitmap, 0, 0);
  return { data: new Uint8Array(ctx.getImageData(0, 0, width, height).data.buffer), width, height };
}

/** Puts pixels on a solid color, for formats without transparency. */
export function flatten(px: Uint8ClampedArray, color: readonly [number, number, number]): void {
  for (let i = 0; i < px.length; i += 4) {
    const a = px[i + 3]! / 255;
    for (let c = 0; c < 3; c++) px[i + c] = Math.round(px[i + c]! * a + color[c]! * (1 - a));
    px[i + 3] = 255;
  }
}

export async function encode(px: Uint8ClampedArray<ArrayBuffer>, width: number, height: number, type: "image/jpeg" | "image/webp", quality: number): Promise<Blob> {
  const canvas = new OffscreenCanvas(width, height);
  const ctx = canvas.getContext("2d");
  if (!ctx) throw new Error("There is not enough memory to export this image.");
  ctx.putImageData(new ImageData(px, width, height), 0, 0);
  const blob = await canvas.convertToBlob({ type, quality });
  if (blob.type !== type) throw new Error("This browser cannot write that format. Choose PNG or JPEG.");
  return blob;
}
