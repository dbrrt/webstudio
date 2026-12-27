import { fail, startTexture } from "../src/texture-boot.svelte.ts";

startTexture().catch(fail);
