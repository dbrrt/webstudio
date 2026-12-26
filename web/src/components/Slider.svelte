<script module lang="ts">
  let gestures = 0;
  /** Changes made with the same key become one undo step. */
  export const gesture = () => `gesture-${++gestures}`;
</script>

<script lang="ts">
  import { tr } from "../i18n.ts";
  interface Props {
    label: string;
    value: number;
    min: number;
    max: number;
    step: number;
    show?: (v: number) => string;
    /** Shows a number field instead of the plain value. */
    entry?: boolean;
    set: (v: number, key: string) => void;
  }
  let { label, value, min, max, step, show = (v) => String(Number(v.toFixed(2))), entry = false, set }: Props = $props();
  let key = gesture();
</script>

<label class={["slider", { entry }]}>
  <span>{label}</span>
  <input type="range" {min} {max} {step} {value} aria-label={label} aria-valuetext={show(value)}
    oninput={(e) => set(Number(e.currentTarget.value), key)} onchange={() => (key = gesture())} />
  {#if entry}
    <input type="number" {min} {max} {step} {value} aria-label={tr`${label} as a number`} onchange={(e) => {
      if (e.currentTarget.checkValidity() && e.currentTarget.value) set(Number(e.currentTarget.value), gesture());
      e.currentTarget.value = String(value);
    }} />
  {:else}<output>{show(value)}</output>{/if}
</label>
