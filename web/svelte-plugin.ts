/** Lets Bun's bundler compile Svelte components and rune modules. */
import type { BunPlugin } from "bun";
import { compile, compileModule } from "svelte/compiler";

export const svelte: BunPlugin = {
  name: "svelte",
  setup(build) {
    const warn = (all: { message: string; filename?: string }[]) => {
      if (all.length) throw new Error(all.map((w) => `${w.filename}: ${w.message}`).join("\n"));
    };
    build.onLoad({ filter: /\.svelte$/ }, async ({ path }) => {
      const { js, warnings } = compile(await Bun.file(path).text(), { filename: path, generate: "client", runes: true });
      warn(warnings);
      return { contents: js.code, loader: "js" };
    });
    const ts = new Bun.Transpiler({ loader: "ts", target: "browser" });
    build.onLoad({ filter: /\.svelte\.ts$/ }, async ({ path }) => {
      const { js, warnings } = compileModule(ts.transformSync(await Bun.file(path).text()), { filename: path, generate: "client" });
      warn(warnings);
      return { contents: js.code, loader: "js" };
    });
  },
};
