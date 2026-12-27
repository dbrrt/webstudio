import { fail, start } from "../src/boot.ts";

start("paths").catch(fail);
