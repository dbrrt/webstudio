import { expect, test } from "bun:test";
import { MODES } from "../../web/src/engine.ts";
import { clipScene, command, differences, SOFT, useBrowser } from "./helpers.ts";

useBrowser();

/** The largest difference in 8-bit steps, with one of the two layers in every mode. */
async function clipped(id: number, opacity: number): Promise<void> {
  await clipScene();
  await command("layer.set", { id: 3, clip: true });
  if (id === 2) await command("layer.set", { id: 3, mode: "soft_light", opacity: 0.8 });
  const found = await differences(MODES.map((mode): [string, object] => ["layer.set", { id, mode, opacity }]));
  console.log(`largest difference for clipped layers, with modes on layer ${id}:`, found);
  for (const v of found) expect(v).toBeLessThanOrEqual(SOFT);
}

test("GPU and engine agree for clipped layers in every blend mode", () => clipped(3, 0.8));
test("they also agree when the layer below has every blend mode", () => clipped(2, 0.7));
