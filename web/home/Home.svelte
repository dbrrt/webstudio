<script lang="ts">
  import { tr } from "../src/i18n.ts";
  import { asset } from "../src/root.ts";
</script>

<main id="home">
  <header>
    <img src={asset("icon.svg")} alt="" width="48" height="48" />
    <div>
      <h1>WebStudio</h1>
      <p>{tr("Pictures and drawings stay on this device.")}</p>
    </div>
  </header>
  <nav id="apps" aria-label={tr("Apps")}>
    <a href="layers/">
      <img src="layers/layers.svg" alt="" width="72" height="72" />
      <strong>Layers</strong>
      <span>{tr("Edit pictures in layers.")}</span>
    </a>
    <a href="paths/">
      <img src="paths/paths.svg" alt="" width="72" height="72" />
      <strong>Paths</strong>
      <span>{tr("Draw shapes and paths.")}</span>
    </a>
  </nav>
</main>
