import { expect, test } from "bun:test";
import { MODES } from "../../web/src/engine.ts";
import { clipScene, command, differences, SOLID, useBrowser } from "./helpers.ts";

useBrowser();

test("GPU and engine agree more closely for clipped layers that are not see-through", async () => {
  await clipScene();
  await command("layer.set", { id: 3, clip: true, mode: "soft_light" });
  await command("paint.fill", { layer: 2, color: [70, 130, 90] });
  await command("paint.fill", { layer: 3, color: [30, 200, 120] });
  const solid = await differences(MODES.map((mode): [string, object] => ["layer.set", { id: 3, mode, opacity: 0.8 }]));
  console.log("largest difference for solid clipped layers, in 8-bit steps:", solid);
  for (const v of solid) expect(v).toBeLessThanOrEqual(SOLID);
});
