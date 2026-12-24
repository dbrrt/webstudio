<script lang="ts">
  import type { Icon as Name } from "../icons.ts";
  import Icon from "./Icon.svelte";
  let { name, label, disabled = false, onclick }: { name: Name; label: string; disabled?: boolean; onclick: () => unknown } = $props();
</script>

<button type="button" class="icon" title={label} aria-label={label} {disabled} {onclick}><Icon {name} /></button>
