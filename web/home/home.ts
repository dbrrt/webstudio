import { flushSync, mount } from "svelte";
import Home from "./Home.svelte";
import { language } from "../src/i18n.ts";
import { asset } from "../src/root.ts";

document.documentElement.lang = language;
const bright = matchMedia("(prefers-color-scheme: light)");
const dress = () => { document.documentElement.dataset.look = bright.matches ? "light" : "dark"; };
dress();
bright.addEventListener("change", dress);
mount(Home, { target: document.body });
flushSync();
document.documentElement.dataset.ready = "true";
if ("serviceWorker" in navigator) navigator.serviceWorker.register(asset("sw.js")).catch(() => {});
