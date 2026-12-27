import { fail, startSound } from "../src/sound-boot.ts";

startSound().catch(fail);
