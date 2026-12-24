<script lang="ts">
  import { available, showKeys, type Action } from "../actions.ts";
  import type { App } from "../app.svelte.ts";
  let { app, action, text, primary = false }: { app: App; action: Action; text: string; primary?: boolean } = $props();
</script>

<button type="button" class={{ primary }} disabled={!available(app, action)} onclick={() => action.run()}
  title={action.keys ? `${action.title} (${showKeys(action.keys)})` : action.title}>{text}</button>
