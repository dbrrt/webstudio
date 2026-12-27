<script lang="ts">
  import ProductSwitch from "../src/components/ProductSwitch.svelte";
  import { tr } from "../src/i18n.ts";
  import { DOCS, PRODUCTS, href, iconHref } from "../src/products.ts";

  function blurb(kind: string) {
    if (kind === "paths") return tr("Draw shapes and paths.");
    if (kind === "sound") return tr("Record, edit, and mix audio.");
    if (kind === "film") return tr("Cut, grade, and export a sequence.");
    if (kind === "fig") return tr("Lay out screens and prototypes.");
    if (kind === "texture") return tr("Paint materials onto a mesh.");
    return tr("Edit pictures in layers.");
  }
</script>

<main id="home">
  <header>
    <ProductSwitch kind="home" />
    <div>
      <h1>WebStudio</h1>
      <p>{tr("Pictures, drawings, sound, film, design, and texture stay on this device.")}</p>
    </div>
    <a class="docs" href={href(DOCS.path)}>{tr("Open the documentation")}</a>
  </header>
  <nav id="apps" aria-label={tr("Apps")}>
    {#each PRODUCTS as product (product.kind)}
      <a href={href(product.path)}>
        <span class="mark"><img src={iconHref(product.icon, "home")} alt="" width="56" height="56" /></span>
        <strong>{product.name}</strong>
        <span>{blurb(product.kind)}</span>
      </a>
    {/each}
  </nav>
</main>
