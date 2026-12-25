import { expect, test } from "bun:test";
import { MODES } from "../../web/src/engine.ts";
import { clipScene, command, differences, SOFT, useBrowser } from "./helpers.ts";

useBrowser();

test("GPU and engine agree for clipped layers in every blend mode", async () => {
  await clipScene();
  await command("layer.set", { id: 3, clip: true });
  const top = await differences(MODES.map((mode): [string, object] => ["layer.set", { id: 3, mode, opacity: 0.8 }]));
  await command("layer.set", { id: 3, mode: "soft_light" });
  const below = await differences(MODES.map((mode): [string, object] => ["layer.set", { id: 2, mode, opacity: 0.7 }]));
  console.log("largest difference for clipped layers, in 8-bit steps:", { top, below });
  for (const v of [...top, ...below]) expect(v).toBeLessThanOrEqual(SOFT);
});
