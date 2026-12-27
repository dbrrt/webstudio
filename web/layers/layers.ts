import { fail, start } from "../src/boot.ts";

start("layers").catch(fail);
