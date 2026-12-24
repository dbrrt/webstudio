<script lang="ts">
  import type { App } from "../app.svelte.ts";
  let { app }: { app: App } = $props();
  const now = $derived(app.working!);
</script>

<label class="working">{now.title}, {now.part}%<progress max="100" value={now.part}></progress></label>
