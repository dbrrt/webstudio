import { SoundEngine, type SessionState } from "./sound.ts";
import { tr } from "./i18n.ts";

function base64(bytes: Uint8Array): string {
  let text = "";
  for (const b of bytes) text += String.fromCharCode(b);
  return btoa(text);
}

export class SoundApp {
  engine: SoundEngine;
  state: SessionState = $state(null!);
  view: "edit" | "mix" = $state("edit");
  selected: number | null = $state(null);
  notice = $state("");
  #ctx: AudioContext | null = null;
  #next = 0;
  #timer = 0;
  #playing = false;
  recording = $state(false);
  meter = $state([0, 0]);
  #record: { stream: MediaStream; ctx: AudioContext; chunks: Float32Array[] } | null = null;

  constructor(engine: SoundEngine) {
    this.engine = engine;
    this.engine.run("session.new", { name: tr("Untitled") });
    this.state = engine.state();
  }

  refresh(): void {
    this.state = this.engine.state();
  }

  run(name: string, params: object = {}): void {
    try {
      this.engine.run(name, params);
      this.notice = "";
      this.refresh();
    } catch (e) {
      this.notice = e instanceof Error ? e.message : String(e);
    }
  }

  async openWav(file: File): Promise<void> {
    try {
      if (!this.state.open) this.engine.run("session.new", { name: tr("Untitled") });
      const bytes = new Uint8Array(await file.arrayBuffer());
      const source = this.engine.importWav(bytes, file.name);
      let track = this.state.tracks.find((t) => t.kind === "audio")?.id;
      this.refresh();
      track = this.state.tracks.find((t) => t.kind === "audio")?.id;
      if (!track) {
        this.engine.run("track.add", { kind: "audio", name: file.name.replace(/\.[^.]+$/, "") });
        this.refresh();
        track = this.state.tracks.at(-1)!.id;
      }
      this.engine.run("clip.add", { track, source, start: this.state.playhead });
      this.refresh();
    } catch (e) {
      this.notice = e instanceof Error ? e.message : String(e);
    }
  }

  bounce(): void {
    try {
      const bytes = this.engine.bounce();
      const blob = new Blob([bytes.slice()], { type: "audio/wav" });
      const a = document.createElement("a");
      a.href = URL.createObjectURL(blob);
      a.download = `${this.state.name || "session"}.wav`;
      a.click();
      URL.revokeObjectURL(a.href);
    } catch (e) {
      this.notice = e instanceof Error ? e.message : String(e);
    }
  }

  save(): void {
    const sources = this.state.sources.map((s) => ({ id: s.id, name: s.name, wav: base64(this.engine.sourceWav(s.id)) }));
    const blob = new Blob([JSON.stringify({ session: this.state, sources })], { type: "application/json" });
    const a = document.createElement("a");
    a.href = URL.createObjectURL(blob);
    a.download = `${this.state.name || "session"}.soundfool`;
    a.click();
    URL.revokeObjectURL(a.href);
  }

  async play(): Promise<void> {
    if (this.#playing) return;
    this.#ctx ??= new AudioContext({ sampleRate: this.state.rate });
    await this.#ctx.resume();
    this.engine.run("transport.play");
    this.#playing = true;
    this.#next = this.#ctx.currentTime + 0.05;
    const pump = () => {
      if (!this.#playing || !this.#ctx) return;
      while (this.#next < this.#ctx.currentTime + 0.2) {
        const frames = 2048;
        const mixed = this.engine.render(frames);
        const buf = this.#ctx.createBuffer(2, frames, this.state.rate);
        const left = buf.getChannelData(0);
        const right = buf.getChannelData(1);
        for (let i = 0; i < frames; i++) {
          left[i] = mixed[i * 2]!;
          right[i] = mixed[i * 2 + 1]!;
        }
        const src = this.#ctx.createBufferSource();
        src.buffer = buf;
        src.connect(this.#ctx.destination);
        src.start(this.#next);
        this.#next += frames / this.state.rate;
        let leftPeak = 0;
        let rightPeak = 0;
        for (let i = 0; i < frames; i++) {
          leftPeak = Math.max(leftPeak, Math.abs(left[i]!));
          rightPeak = Math.max(rightPeak, Math.abs(right[i]!));
        }
        this.meter = [Math.max(leftPeak, this.meter[0]! * 0.86), Math.max(rightPeak, this.meter[1]! * 0.86)];
      }
      this.refresh();
      if (this.state.playhead >= this.state.length) this.stop();
      else this.#timer = requestAnimationFrame(pump);
    };
    pump();
  }

  stop(): void {
    this.#playing = false;
    cancelAnimationFrame(this.#timer);
    this.engine.run("transport.stop");
    this.meter = [0, 0];
    this.refresh();
  }

  async record(): Promise<void> {
    if (this.recording) return this.finishRecord();
    try {
      const stream = await navigator.mediaDevices.getUserMedia({ audio: true });
      const ctx = new AudioContext({ sampleRate: this.state.rate });
      const src = ctx.createMediaStreamSource(stream);
      const proc = ctx.createScriptProcessor(4096, 1, 1);
      const chunks: Float32Array[] = [];
      proc.onaudioprocess = (e) => chunks.push(e.inputBuffer.getChannelData(0).slice());
      src.connect(proc);
      proc.connect(ctx.destination);
      this.#record = { stream, ctx, chunks };
      this.recording = true;
    } catch (e) {
      this.notice = e instanceof Error ? e.message : String(e);
    }
  }

  async finishRecord(): Promise<void> {
    const rec = this.#record;
    this.#record = null;
    this.recording = false;
    if (!rec) return;
    rec.stream.getTracks().forEach((t) => t.stop());
    await rec.ctx.close();
    const frames = rec.chunks.reduce((n, c) => n + c.length, 0);
    const samples = new Float32Array(frames);
    let at = 0;
    for (const c of rec.chunks) {
      samples.set(c, at);
      at += c.length;
    }
    const wav = pcmWav(samples, this.state.rate);
    const file = new File([wav], "Take.wav", { type: "audio/wav" });
    await this.openWav(file);
  }
}

function pcmWav(samples: Float32Array, rate: number): ArrayBuffer {
  const data = samples.length * 2;
  const out = new ArrayBuffer(44 + data);
  const v = new DataView(out);
  const text = (at: number, s: string) => [...s].forEach((c, i) => v.setUint8(at + i, c.charCodeAt(0)));
  text(0, "RIFF");
  v.setUint32(4, 36 + data, true);
  text(8, "WAVE");
  text(12, "fmt ");
  v.setUint32(16, 16, true);
  v.setUint16(20, 1, true);
  v.setUint16(22, 1, true);
  v.setUint32(24, rate, true);
  v.setUint32(28, rate * 2, true);
  v.setUint16(32, 2, true);
  v.setUint16(34, 16, true);
  text(36, "data");
  v.setUint32(40, data, true);
  for (let i = 0; i < samples.length; i++) v.setInt16(44 + i * 2, Math.max(-1, Math.min(1, samples[i]!)) * 32767, true);
  return out;
}
