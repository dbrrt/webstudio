import { fail, startFilm } from "../src/film-boot.ts";

startFilm().catch(fail);
