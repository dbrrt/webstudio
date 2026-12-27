import { expect, test } from "bun:test";
import { gpuKind } from "./gpu.ts";

test("GPU kind prefers WebGPU when it is present", () => {
  expect(gpuKind({ navigator: { gpu: {} }, webgl2: true })).toBe("webgpu");
});

test("GPU kind falls back to WebGL2 when WebGPU is missing", () => {
  expect(gpuKind({ navigator: {}, webgl2: true })).toBe("webgl2");
});

test("GPU kind is none when neither API is present", () => {
  expect(gpuKind({ navigator: {}, webgl2: false })).toBe("none");
});
