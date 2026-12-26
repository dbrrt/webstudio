import { expect, test } from "bun:test";
import { fileNames, pack, readSettings, START, zip } from "./export.ts";

test("file names differ and are accepted everywhere", () => {
  expect(fileNames(["Button", "button", "Button 2", "Button", "a/b:c", "  ", "..", "CON", "nul.txt", "Größe", "x\u0000y"]))
    .toEqual(["Button", "button 2", "Button 2 2", "Button 3", "a-b-c", "Untitled", "Untitled 2", "_CON", "_nul.txt", "Größe", "x-y"]);
  const many = fileNames([..."é e\u0301 E\u0301".split(" "), "x".repeat(200), "x".repeat(300)]);
  expect(new Set(many.map((n) => n.normalize().toLowerCase())).size).toBe(5);
  expect(many[3]!.length).toBe(80);
});

test("other programs read the ZIP file", async () => {
  const files = [{ name: "Größe.txt", data: new TextEncoder().encode("hello") }, { name: "empty.bin", data: new Uint8Array() }, { name: "b.bin", data: Uint8Array.from({ length: 70000 }, (_, i) => i * 7) }];
  const path = `${process.env.TMPDIR ?? "/tmp"}/webstudio-${crypto.randomUUID()}.zip`;
  await Bun.write(path, zip(files, new Date(2026, 0, 2, 3, 4, 6)));
  try {
    const check = Bun.spawnSync(["python3", "-I", "-c", `import sys, zipfile
z = zipfile.ZipFile(sys.argv[1])
assert z.testzip() is None
for i in z.infolist(): print(i.filename, i.file_size, i.date_time)
print(z.read("Größe.txt").decode())`, path]);
    expect(check.stderr.toString()).toBe("");
    expect(check.stdout.toString()).toBe("Größe.txt 5 (2026, 1, 2, 3, 4, 6)\nempty.bin 0 (2026, 1, 2, 3, 4, 6)\nb.bin 70000 (2026, 1, 2, 3, 4, 6)\nhello\n");
  } finally {
    await Bun.file(path).delete();
  }
});

test("pictures on a sheet do not overlap and keep their distance", () => {
  let seed = 5;
  const random = (n: number) => (seed = (seed * 48271) % 2147483647) % n;
  for (const gap of [0, 3]) {
    const sizes = Array.from({ length: 60 }, () => [1 + random(90), 1 + random(60)] as [number, number]);
    const { width, height, at } = pack(sizes, gap);
    for (const [i, [w, h]] of sizes.entries()) {
      const [x, y] = at[i]!;
      expect(x >= 0 && y >= 0 && x + w <= width && y + h <= height).toBe(true);
      for (let j = 0; j < i; j++) {
        const [[u, v], [p, q]] = [at[j]!, sizes[j]!];
        expect(x >= u + p + gap || u >= x + w + gap || y >= v + q + gap || v >= y + h + gap).toBe(true);
      }
    }
    expect(width * height).toBeLessThan(sizes.reduce((n, [w, h]) => n + (w + gap) * (h + gap), 0) * 1.6);
  }
  expect(pack([[10, 20]], 5)).toEqual({ width: 10, height: 20, at: [[0, 0]] });
});

test("stored settings are checked", () => {
  expect(readSettings(null)).toEqual(START);
  expect(readSettings({ type: "webp", scale: 50, quality: 1000, fill: "red", what: "nothing", more: 1, loop: "yes", trim: false })).toEqual({ ...START, type: "webp", scale: 50, trim: false });
  expect(readSettings({ type: "toString", delay: Number.NaN })).toEqual(START);
});
