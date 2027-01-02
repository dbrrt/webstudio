import { expect, test } from "bun:test";
import { clampCrop, handleCursor, moveCrop, resizeCrop } from "./crop.ts";
import { toolCursor } from "./tools.ts";

test("clampCrop clips to document bounds and rejects empty rectangles", () => {
  expect(clampCrop({ x: -20, y: 10.4, width: 120.2, height: 400 }, 400, 300)).toEqual({ x: 0, y: 10, width: 100, height: 290 });
  expect(clampCrop({ x: 400, y: 50, width: 20, height: 20 }, 400, 300)).toBeNull();
  expect(clampCrop({ x: 10, y: 10, width: 0, height: 50 }, 400, 300)).toBeNull();
});

test("moveCrop keeps the crop box inside the document", () => {
  const box = { x: 100, y: 50, width: 200, height: 150 };
  expect(moveCrop(box, 25, -10, 400, 300)).toEqual({ x: 125, y: 40, width: 200, height: 150 });
  expect(moveCrop(box, -500, 500, 400, 300)).toEqual({ x: 0, y: 150, width: 200, height: 150 });
  expect(moveCrop(box, 500, -500, 400, 300)).toEqual({ x: 200, y: 0, width: 200, height: 150 });
});

test("resizeCrop adjusts the dragged edge or corner and keeps at least 1 × 1 px", () => {
  const box = { x: 100, y: 50, width: 200, height: 150 };
  expect(resizeCrop(box, [-1, -1], [80, 30], 400, 300)).toEqual({ x: 80, y: 30, width: 220, height: 170 });
  expect(resizeCrop(box, [1, 0], [500, 120], 400, 300)).toEqual({ x: 100, y: 50, width: 300, height: 150 });
  expect(resizeCrop(box, [-1, 0], [350, 120], 400, 300)).toEqual({ x: 299, y: 50, width: 1, height: 150 });
  expect(resizeCrop(box, [0, 1], [150, 10], 400, 300)).toEqual({ x: 100, y: 50, width: 200, height: 1 });
});

test("handleCursor matches each handle and rotates with the view", () => {
  expect(handleCursor([-1, -1])).toBe("nwse-resize");
  expect(handleCursor([1, -1])).toBe("nesw-resize");
  expect(handleCursor([0, -1])).toBe("ns-resize");
  expect(handleCursor([1, 0])).toBe("ew-resize");
  expect(handleCursor([1, 0], 90)).toBe("ns-resize");
  expect(handleCursor([0, 1], 90)).toBe("ew-resize");
});

test("toolCursor changes when hovering the image area and while dragging", () => {
  expect(toolCursor("crop", { doc: false, inside: true, dragging: false })).toBe("");
  expect(toolCursor("crop", { doc: true, inside: false, dragging: false })).toBe("");
  expect(toolCursor("crop", { doc: true, inside: true, dragging: false })).toBe("crosshair");
  expect(toolCursor("crop", { doc: true, inside: false, dragging: true })).toBe("crosshair");
  expect(toolCursor("brush", { doc: true, inside: true, dragging: false })).toBe("crosshair");
  expect(toolCursor("move", { doc: true, inside: true, dragging: false })).toBe("move");
  expect(toolCursor("text", { doc: true, inside: true, dragging: false })).toBe("text");
  expect(toolCursor("hand", { doc: true, inside: false, dragging: false })).toBe("grab");
  expect(toolCursor("hand", { doc: true, inside: true, dragging: true })).toBe("grabbing");
  expect(toolCursor("rectangle", { doc: true, inside: true, dragging: false, overSelection: true })).toBe("move");
  expect(toolCursor("slice", { doc: true, inside: true, dragging: false, overSlice: true })).toBe("move");
});
