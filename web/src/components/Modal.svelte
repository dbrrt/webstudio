<script lang="ts">
  import type { Snippet } from "svelte";
  let { label, onclose, finder = false, preview = false, children }: { label: string; onclose: () => void; finder?: boolean; preview?: boolean; children: Snippet } = $props();
  const show = (d: HTMLDialogElement) => d.showModal();
</script>

<!-- svelte-ignore a11y_click_events_have_key_events, a11y_no_noninteractive_element_interactions -->
<dialog class={{ finder, preview }} aria-label={label} {onclose} {@attach show} onclick={(e) => finder && e.target === e.currentTarget && e.currentTarget.close()}>{@render children()}</dialog>
