import { expect, test } from "bun:test";
import { page, useBrowser } from "./helpers.ts";

useBrowser("sound/");

test("SoundFool opens a session, loads the demo song, and can bounce a mix", async () => {
  await page.wait("SoundFool", () => document.title === "SoundFool" && document.documentElement.dataset.ready === "true");
  expect(await page.run(() => document.title)).toBe("SoundFool");
  expect(await page.run(() => (globalThis as any).soundfool.app.state.open)).toBe(true);

  await page.run(() => [...document.querySelectorAll<HTMLButtonElement>("#sound button")].find((b) => b.textContent?.trim() === "Open the demo song")!.click());
  expect(await page.run(() => (globalThis as any).soundfool.app.state.tracks.map((t: { name: string }) => t.name))).toEqual(["Drums", "Hats", "Bass", "Keys"]);
  expect(await page.run(() => (globalThis as any).soundfool.app.state.clips.length)).toBeGreaterThan(0);

  const bounced = await page.run(() => {
    const bytes = (globalThis as any).soundfool.app.engine.bounce() as Uint8Array;
    return { size: bytes.length, riff: String.fromCharCode(...bytes.slice(0, 4)), wave: String.fromCharCode(...bytes.slice(8, 12)) };
  });
  expect(bounced.size).toBeGreaterThan(44);
  expect(bounced.riff).toBe("RIFF");
  expect(bounced.wave).toBe("WAVE");

  await page.run(() => [...document.querySelectorAll<HTMLButtonElement>("#sound button")].find((b) => b.textContent?.trim() === "Mix")!.click());
  await page.wait("mix", () => document.querySelectorAll("#mixer article").length === 4);
  expect(await page.run(() => document.querySelectorAll("#mixer article").length)).toBe(4);
});
