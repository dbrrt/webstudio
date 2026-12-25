import { expect, test } from "bun:test";
import { MODES } from "../../web/src/engine.ts";
import { command, differences, fresh, scene, SOFT, SOLID, useBrowser } from "./helpers.ts";

useBrowser();

test("GPU and engine agree for every blend mode", async () => {
  const steps = MODES.map((mode): [string, object] => ["layer.set", { id: 2, mode, opacity: 0.8 }]);
  await scene();
  const soft = await differences(steps);
  await fresh(320, 300, [90, 140, 200]);
  await command("paint.stroke", { brush: { layer: 1, color: [250, 30, 90], size: 200, hardness: 0 }, points: [[20, 20, 1], [300, 280, 1]] });
  await command("layer.add");
  await command("paint.fill", { layer: 2, color: [30, 200, 120] });
  await command("paint.stroke", { brush: { layer: 2, color: [240, 220, 10], size: 200, hardness: 0 }, points: [[300, 20, 1], [20, 280, 1]] });
  const solid = await differences(steps);
  console.log("largest difference by blend mode, in 8-bit steps:", Object.fromEntries(MODES.map((m, i) => [m, { soft: soft[i], solid: solid[i] }])));
  MODES.forEach((mode, i) => {
    expect(soft[i]!, mode).toBeLessThanOrEqual(SOFT);
    expect(solid[i]!, mode).toBeLessThanOrEqual(SOLID);
  });
});
