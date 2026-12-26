/** GPU versions of engine/src/blend.zig, adjust.zig and composite.zig. Colors are premultiplied. */

const HEAD = `#version 300 es
precision highp float;
precision highp int;
precision highp sampler2D;
precision highp sampler3D;
`;

/** Places a tile in the view. Row 0 of every target is the top of the image. */
export const TILE_VERTEX = `${HEAD}
uniform vec3 u_quad; // x, y and size in target pixels
uniform vec2 u_target;
out vec2 v_uv;
void main() {
  v_uv = vec2(gl_VertexID & 1, gl_VertexID >> 1);
  gl_Position = vec4((u_quad.xy + v_uv * u_quad.z) / u_target * 2.0 - 1.0, 0.0, 1.0);
}`;

export const FULL_VERTEX = `${HEAD}
void main() { gl_Position = vec4(vec2(gl_VertexID & 1, gl_VertexID >> 1) * 4.0 - 1.0, 0.0, 1.0); }`;

const BLEND = `
float lum(vec3 c) { return dot(c, vec3(0.3, 0.59, 0.11)); }
float top(vec3 c) { return max(c.r, max(c.g, c.b)); }
float low(vec3 c) { return min(c.r, min(c.g, c.b)); }
vec3 setLum(vec3 c, float l) {
  c += l - lum(c);
  float n = low(c), x = top(c);
  if (n < 0.0) c = l + (c - l) * l / (l - n);
  if (x > 1.0) c = l + (c - l) * (1.0 - l) / (x - l);
  return c;
}
vec3 setSat(vec3 c, float s) {
  float n = low(c), d = top(c) - n;
  return d <= 0.0 ? vec3(0.0) : (c - n) * s / d;
}
float hard(float b, float s) { return s <= 0.5 ? b * 2.0 * s : b + (2.0 * s - 1.0) - b * (2.0 * s - 1.0); }
float dodge(float b, float s) { return b <= 0.0 ? 0.0 : s >= 1.0 ? 1.0 : min(1.0, b / (1.0 - s)); }
float burn(float b, float s) { return b >= 1.0 ? 1.0 : s <= 0.0 ? 0.0 : 1.0 - min(1.0, (1.0 - b) / s); }
float channel(int m, float b, float s) {
  switch (m) {
    case 1: return b * s;
    case 2: return b + s - b * s;
    case 3: return hard(s, b);
    case 4: return min(b, s);
    case 5: return max(b, s);
    case 6: return dodge(b, s);
    case 7: return burn(b, s);
    case 8: return hard(b, s);
    case 9: return s <= 0.5 ? b - (1.0 - 2.0 * s) * b * (1.0 - b)
      : b + (2.0 * s - 1.0) * ((b <= 0.25 ? ((16.0 * b - 12.0) * b + 4.0) * b : sqrt(b)) - b);
    case 10: return abs(b - s);
    case 11: return b + s - 2.0 * b * s;
    case 22: return max(0.0, b - s);
    case 23: return b <= 0.0 ? 0.0 : s <= 0.0 ? 1.0 : min(1.0, b / s);
    case 18: return s <= 0.5 ? burn(b, 2.0 * s) : dodge(b, 2.0 * s - 1.0);
    case 19: return clamp(b + 2.0 * s - 1.0, 0.0, 1.0);
    case 20: return s <= 0.5 ? min(b, 2.0 * s) : max(b, 2.0 * s - 1.0);
    case 21: return b + s >= 0.999 ? 1.0 : 0.0;
    case 16: return min(1.0, b + s);
    case 17: return max(0.0, b + s - 1.0);
  }
  return s;
}
vec3 blend(int m, vec3 b, vec3 s) {
  switch (m) {
    case 12: return setLum(setSat(s, top(b) - low(b)), lum(b));
    case 13: return setLum(setSat(b, top(s) - low(s)), lum(b));
    case 14: return setLum(s, lum(b));
    case 15: return setLum(b, lum(s));
    case 24: return lum(s) < lum(b) ? s : b;
    case 25: return lum(s) > lum(b) ? s : b;
  }
  return vec3(channel(m, b.r, s.r), channel(m, b.g, s.g), channel(m, b.b, s.b));
}
vec4 over(int mode, vec4 b, vec4 s) {
  if (s.a <= 0.0) return b;
  if (mode == 0 || b.a <= 0.0) return s + b * (1.0 - s.a);
  vec3 m = blend(mode, b.rgb / b.a, s.rgb / s.a);
  return vec4(s.rgb * (1.0 - b.a) + b.rgb * (1.0 - s.a) + s.a * b.a * m, s.a + b.a * (1.0 - s.a));
}
vec4 atop(int mode, vec4 b, vec4 s) {
  if (s.a <= 0.0 || b.a <= 0.0) return b;
  return vec4(b.rgb * (1.0 - s.a) + s.a * b.a * blend(mode, b.rgb / b.a, s.rgb / s.a), b.a);
}`;

/** Writes a tile as it is, or blended with a copy of the image below it. */
export const TILE_FRAGMENT = `${HEAD}
uniform sampler2D u_tile, u_mask, u_back, u_own, u_front;
uniform float u_opacity, u_left; // u_left: how much of u_front is drawn, which covers u_own, or below 0 for no effects
uniform bool u_straight, u_masked, u_clip;
uniform int u_mode;
in vec2 v_uv;
out vec4 o;
${BLEND}
void main() {
  vec4 s = texture(u_tile, v_uv);
  if (u_straight) s.rgb *= s.a;
  float k = u_opacity * (u_masked ? texture(u_mask, v_uv).r : 1.0);
  s *= k;
  if (u_left >= 0.0) { // see behindShare in style.zig
    float a = texture(u_own, v_uv).a, left = texture(u_front, v_uv).a * u_left * k;
    if (left < a) s *= (1.0 - a) / (1.0 - left);
  }
  if (u_mode == 0) { o = s; return; }
  vec4 b = texelFetch(u_back, ivec2(gl_FragCoord.xy), 0);
  o = u_clip ? atop(u_mode, b, s) : over(u_mode, b, s);
}`;

/** Combines a backdrop with a source image, or with an adjusted copy of itself. */
export const COMBINE_FRAGMENT = `${HEAD}
uniform sampler2D u_back, u_source, u_mask, u_lut;
uniform sampler3D u_cube;
uniform int u_mode, u_kind; // kind 0 image, 1 tone tables, 2 hue and saturation, 3 tables of a gray, 4 vibrance, 5 matrix, 6 matrix that keeps lightness, 7 lookup table
uniform float u_opacity;
uniform bool u_masked, u_stepped, u_clip, u_through;
uniform vec3 u_params, u_add, u_range; // u_range: center, width and softness of the hues to change
uniform vec3 u_low, u_high; // colors at the first and last step of a lookup table
uniform mat3 u_matrix;
out vec4 o;
${BLEND}
float tone(float v, int c) {
  float f = clamp(v, 0.0, 1.0) * 255.0;
  if (u_stepped) return texelFetch(u_lut, ivec2(int(f + 0.5), c), 0).r;
  int i = int(f);
  return mix(texelFetch(u_lut, ivec2(i, c), 0).r, texelFetch(u_lut, ivec2(min(i + 1, 255), c), 0).r, fract(f));
}
vec3 tones(vec3 c) { return vec3(tone(c.r, 0), tone(c.g, 1), tone(c.b, 2)); }
vec3 vibrance(vec3 c) {
  float k = (1.0 + u_params.x * (1.0 - top(c) + low(c))) * (1.0 + u_params.y), l = lum(c);
  return clamp(l + (c - l) * k, 0.0, 1.0);
}
vec3 hueSat(vec3 c) {
  float x = top(c), n = low(c), d = x - n, l = (x + n) / 2.0, s = 0.0, h = 0.0;
  if (d > 1e-6) {
    s = d / max(1e-6, 1.0 - abs(2.0 * l - 1.0));
    h = x == c.r ? (c.g - c.b) / d : x == c.g ? (c.b - c.r) / d + 2.0 : (c.r - c.g) / d + 4.0;
  }
  float part = 1.0;
  if (u_range.y < 360.0) {
    float away = abs(mod(h - u_range.x / 60.0 + 3.0, 6.0) - 3.0) * 60.0 - u_range.y / 2.0;
    part = d <= 1e-6 ? 0.0 : away <= 0.0 ? 1.0 : away >= u_range.z ? 0.0 : 1.0 - away / u_range.z;
  }
  h = mod(h + u_params.x / 60.0, 6.0);
  s = clamp(s * (1.0 + u_params.y / 100.0), 0.0, 1.0);
  float k = u_params.z / 100.0;
  l = k < 0.0 ? l * (1.0 + k) : l + (1.0 - l) * k;
  vec3 m = mod(h + vec3(0.0, 4.0, 2.0), 6.0);
  return mix(c, l + (1.0 - abs(2.0 * l - 1.0)) * s * (clamp(abs(m - 3.0) - 1.0, 0.0, 1.0) - 0.5), part);
}
vec3 lookup(vec3 c) {
  int last = textureSize(u_cube, 0).x - 1;
  vec3 p = clamp((c - u_low) / (u_high - u_low), 0.0, 1.0) * float(last);
  ivec3 i = min(ivec3(p), last - 1);
  vec3 f = p - vec3(i), sum = vec3(0.0);
  for (int k = 0; k < 8; k++) {
    ivec3 d = ivec3(k & 1, k >> 1 & 1, k >> 2);
    vec3 w = mix(1.0 - f, f, vec3(d));
    sum += w.x * w.y * w.z * texelFetch(u_cube, i + d, 0).rgb;
  }
  return sum;
}
void main() {
  ivec2 at = ivec2(gl_FragCoord.xy);
  vec4 b = texelFetch(u_back, at, 0);
  float k = u_opacity * (u_masked ? texelFetch(u_mask, at, 0).r : 1.0);
  if (u_kind > 0) {
    if (b.a <= 0.0) { o = b; return; }
    vec3 c = b.rgb / b.a;
    vec3 a = u_kind == 1 ? tones(c) : u_kind == 2 ? hueSat(c) : u_kind == 3 ? tones(vec3(dot(c, u_params))) : u_kind == 4 ? vibrance(c) : u_kind == 7 ? lookup(c) : clamp(u_matrix * c + u_add, 0.0, 1.0);
    if (u_kind == 6) a = setLum(a, lum(c));
    o = vec4(mix(b.rgb, blend(u_mode, c, a) * b.a, k), b.a);
    return;
  }
  vec4 s = texelFetch(u_source, at, 0);
  if (u_through) { o = mix(b, s, k); return; }
  s *= k;
  o = u_clip ? atop(u_mode, b, s) : over(u_mode, b, s);
}`;

/** Draws the finished image, the area around it, transparency and the selection outline. */
export const PRESENT_FRAGMENT = `${HEAD}
uniform sampler2D u_image, u_selection;
uniform vec4 u_view; // document x and y at the top left, scale, target height
uniform vec2 u_size;
uniform vec3 u_around;
uniform float u_time, u_dpr, u_shrink;
uniform bool u_selected, u_plain, u_cover; // u_cover: whether what is not selected shows in red
out vec4 o;
float sel(ivec2 p) { return texelFetch(u_selection, clamp(ivec2(vec2(p) * u_shrink), ivec2(0), textureSize(u_selection, 0) - 1), 0).r; }
void main() {
  ivec2 at = ivec2(gl_FragCoord.xy);
  if (!u_plain) at.y = int(u_view.w) - 1 - at.y;
  vec4 c = u_shrink < 1.0 ? texture(u_image, (vec2(at) + 0.5) * u_shrink / vec2(textureSize(u_image, 0))) : texelFetch(u_image, at, 0);
  if (u_plain) { o = vec4(c.rgb + 0.5 * (1.0 - c.a), 1.0); return; }
  vec2 p = u_view.xy + (vec2(at) + 0.5) / u_view.z;
  if (p.x < 0.0 || p.y < 0.0 || p.x >= u_size.x || p.y >= u_size.y) { o = vec4(u_around, 1.0); return; }
  ivec2 cell = at / int(8.0 * u_dpr);
  vec3 under = (cell.x + cell.y) % 2 == 0 ? vec3(0.80) : vec3(0.66);
  o = vec4(c.rgb + under * (1.0 - c.a), 1.0);
  if (u_cover) { o.rgb = mix(o.rgb, vec3(0.9, 0.1, 0.2), 0.5 * (1.0 - sel(at))); return; }
  if (u_selected) {
    bool here = sel(at) >= 0.5;
    int w = int(max(1.0, u_dpr));
    if (here != (sel(at + ivec2(w, 0)) >= 0.5) || here != (sel(at + ivec2(0, w)) >= 0.5) ||
        (here && (p.x * u_view.z < u_dpr || p.y * u_view.z < u_dpr ||
          (u_size.x - p.x) * u_view.z < u_dpr || (u_size.y - p.y) * u_view.z < u_dpr)))
      o = vec4(vec3(mod(float(at.x + at.y) / u_dpr + u_time * 12.0, 8.0) < 4.0 ? 0.0 : 1.0), 1.0);
  }
}`;
