<script lang="ts">
  import { untrack } from "svelte";
  import type { App, Question, Values } from "../app.svelte.ts";
  import Modal from "./Modal.svelte";
  import Working from "./Working.svelte";
  import { tr } from "../i18n.ts";
  let { app, question, done }: { app: App; question: Question; done: (v: Values | null) => void } = $props();
  const values: Values = $state(untrack(() => Object.fromEntries(question.fields.map((f) => [f.key, f.value]))));
  let accepted = false;
  let form: HTMLFormElement;
  /** Answers at once: browsers report the closing later, and a preview could start in between. */
  function submit(e: SubmitEvent) {
    e.preventDefault();
    accepted = true;
    form.closest("dialog")!.close();
    done({ ...values });
  }
  $effect(() => {
    const now = $state.snapshot(values);
    if (question.change && form.checkValidity()) question.change(now);
  });
</script>

<Modal label={question.title} preview={!!question.change} onclose={() => accepted || done(null)}>
  <form method="dialog" bind:this={form} onsubmit={submit}>
    <h2>{question.title}</h2>
    {#if question.note}<p class="note">{question.note}</p>{/if}
    {#each question.fields as f (f.key)}
      <label class="row"><span>{f.label}</span>
        {#if f.options}
          <select bind:value={values[f.key]}>{#each f.options as [value, text] (value)}<option {value}>{text}</option>{/each}</select>
        {:else if typeof f.value === "boolean"}
          <input type="checkbox" checked={values[f.key] as boolean} onchange={(e) => (values[f.key] = e.currentTarget.checked)} />
        {:else if typeof f.value === "number"}
          <input type="number" required min={f.min} max={f.max} step={f.step ?? 1} bind:value={values[f.key]} />
        {:else if f.color}
          <input type="color" bind:value={values[f.key]} />
        {:else}
          <input type="text" required bind:value={values[f.key]} />
        {/if}
      </label>
    {/each}
    {#if question.change}<div class="wait">{#if app.working}<Working {app} />{/if}</div>{/if}
    <div class="buttons">
      <button type="button" onclick={(e) => e.currentTarget.closest("dialog")!.close()}>{tr("Cancel")}</button>
      <button type="submit" class="primary">{question.submit}</button>
    </div>
  </form>
</Modal>
