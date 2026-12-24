export type Color = [number, number, number];

export const toHex = (c: Color) => `#${c.map((v) => v.toString(16).padStart(2, "0")).join("")}`;
export const fromHex = (v: string) => [1, 3, 5].map((i) => parseInt(v.slice(i, i + 2), 16)) as Color;
