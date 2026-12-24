<script module lang="ts">
  let gestures = 0;
  /** Changes made with the same key become one undo step. */
  export const gesture = () => `gesture-${++gestures}`;
</script>

<script lang="ts">
  interface Props {
    label: string;
    value: number;
    min: number;
    max: number;
    step: number;
    show?: (v: number) => string;
    set: (v: number, key: string) => void;
  }
  let { label, value, min, max, step, show = (v) => String(Number(v.toFixed(2))), set }: Props = $props();
  let key = gesture();
</script>

<label class="slider">
  <span>{label}</span>
  <input type="range" {min} {max} {step} {value} aria-label={label} aria-valuetext={show(value)}
    oninput={(e) => set(Number(e.currentTarget.value), key)} onchange={() => (key = gesture())} />
  <output>{show(value)}</output>
</label>
