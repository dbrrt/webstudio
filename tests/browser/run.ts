/** Runs each browser and server test file in its own process, several at a time: software rendering uses many cores.
 * JOBS changes how many. */
import { join } from "node:path";
import { Glob } from "bun";

const files = [...new Glob("{browser,server}/*.test.ts").scanSync(join(import.meta.dir, ".."))].sort();
let failed = false;
await Promise.all(Array.from({ length: Number(process.env.JOBS) || 3 }, async () => {
  for (let f = files.shift(); f; f = files.shift()) {
    const start = performance.now();
    const p = Bun.spawn(["bun", "test", join(import.meta.dir, "..", f), "--timeout", "45000"], { stdout: "pipe", stderr: "pipe" });
    const [out, err, code] = await Promise.all([new Response(p.stdout).text(), new Response(p.stderr).text(), p.exited]);
    console.log(`\n${code ? "FAILED" : "passed"} ${f} in ${((performance.now() - start) / 1000).toFixed(1)} s\n${out}${err}`);
    failed ||= code !== 0;
  }
}));
process.exit(failed ? 1 : 0);
