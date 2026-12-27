<script lang="ts">
  import ProductSwitch from "../src/components/ProductSwitch.svelte";
  import { tr } from "../src/i18n.ts";
  import { DOCS, PRODUCTS, href, iconHref } from "../src/products.ts";
</script>

<main id="home">
  <header>
    <ProductSwitch kind="home" />
    <div>
      <h1>WebStudio</h1>
      <p>{tr("Pictures, drawings, and sound stay on this device.")}</p>
    </div>
  </header>
  <nav id="apps" aria-label={tr("Apps")}>
    {#each PRODUCTS as product (product.kind)}
      <a href={href(product.path)}>
        <img src={iconHref(product.icon, "home")} alt="" width="72" height="72" />
        <strong>{product.name}</strong>
        <span>{product.kind === "paths" ? tr("Draw shapes and paths.") : product.kind === "sound" ? tr("Record, edit, and mix audio.") : tr("Edit pictures in layers.")}</span>
      </a>
    {/each}
  </nav>
  <p class="docs"><a href={href(DOCS.path)}>{tr("Open the documentation")}</a></p>
</main>
