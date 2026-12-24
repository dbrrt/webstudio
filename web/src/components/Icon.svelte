<script lang="ts">
  import { PATHS, type Icon } from "../icons.ts";
  let { name }: { name: Icon } = $props();
</script>

<svg viewBox="0 0 20 20" aria-hidden="true"><path d={PATHS[name]} /></svg>
