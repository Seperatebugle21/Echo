import { eqFrequencies } from '../store/settings';

// One audio graph for everything Echo plays:
//   deck A ─┐
//            ├─ preamp → 6-band EQ → mono/stereo → analyser → volume → output device
//   deck B ─┘
// Two decks give gapless playback and equal-power crossfades between songs.

export interface DeckTrack { url: string; gainDb: number; key: string }

class Deck {
  el = new Audio();
  source: MediaElementAudioSourceNode;
  gain: GainNode;
  key = '';
  gainDb = 0;
  constructor(ctx: AudioContext, out: AudioNode) {
    this.el.crossOrigin = 'anonymous';
    this.el.preload = 'auto';
    (this.el as any).preservesPitch = true;
    this.source = ctx.createMediaElementSource(this.el);
    this.gain = ctx.createGain();
    this.source.connect(this.gain).connect(out);
  }
  load(track: DeckTrack) {
    this.key = track.key;
    this.gainDb = track.gainDb;
    this.el.src = track.url;
    this.el.load();
  }
  clear() {
    this.key = '';
    this.el.pause();
    this.el.removeAttribute('src');
    this.el.load();
  }
}

export type EngineEvent = 'play' | 'pause' | 'ended' | 'advance' | 'error' | 'waiting' | 'playing' | 'loaded' | 'nearEnd';

export class AudioEngine {
  readonly ctx: AudioContext;
  private decks: [Deck, Deck];
  private active = 0;
  private preamp: GainNode;
  private bands: BiquadFilterNode[];
  private monoNode: GainNode;
  private stereoNode: GainNode;
  readonly analyser: AnalyserNode;
  private volume: GainNode;
  private listeners = new Map<EngineEvent, Set<(arg?: any) => void>>();
  private nextTrack: DeckTrack | null = null;
  private transitioning = false;
  private nearEndSent = false;
  mode: 'direct' | 'gapless' | 'crossfade' = 'gapless';
  crossfadeSeconds = 6;
  private monitor = 0;

  constructor() {
    this.ctx = new AudioContext({ latencyHint: 'playback' });
    this.preamp = this.ctx.createGain();
    this.bands = eqFrequencies.map((frequency, i) => {
      const f = this.ctx.createBiquadFilter();
      f.type = i === 0 ? 'lowshelf' : i === eqFrequencies.length - 1 ? 'highshelf' : 'peaking';
      f.frequency.value = frequency;
      f.Q.value = 1.1;
      f.gain.value = 0;
      return f;
    });
    this.monoNode = this.ctx.createGain();
    this.monoNode.channelCount = 1;
    this.monoNode.channelCountMode = 'explicit';
    this.monoNode.channelInterpretation = 'speakers';
    this.stereoNode = this.ctx.createGain();
    this.analyser = this.ctx.createAnalyser();
    this.analyser.fftSize = 2048;
    this.analyser.smoothingTimeConstant = 0.72;
    this.volume = this.ctx.createGain();
    let node: AudioNode = this.preamp;
    for (const band of this.bands) { node.connect(band); node = band; }
    node.connect(this.stereoNode).connect(this.analyser);
    this.monoNode.connect(this.analyser);
    this.analyser.connect(this.volume).connect(this.ctx.destination);
    this.decks = [new Deck(this.ctx, this.preamp), new Deck(this.ctx, this.preamp)];
    this.decks.forEach((deck, i) => this.wire(deck, i));
    this.monitor = window.setInterval(() => this.tick(), 50);
  }

  private wire(deck: Deck, i: number) {
    const el = deck.el;
    const isActive = () => i === this.active;
    el.addEventListener('play', () => isActive() && this.emit('play'));
    el.addEventListener('pause', () => isActive() && !this.transitioning && this.emit('pause'));
    el.addEventListener('waiting', () => isActive() && this.emit('waiting'));
    el.addEventListener('playing', () => isActive() && this.emit('playing'));
    el.addEventListener('loadedmetadata', () => isActive() && this.emit('loaded', el.duration));
    el.addEventListener('ended', () => {
      if (!isActive() || this.transitioning) return;
      // Gapless normally hands over before this; this covers very short songs and direct mode.
      if (this.mode !== 'direct' && this.nextTrack && this.inactive.key === this.nextTrack.key) this.handOver(0);
      else this.emit('ended');
    });
    el.addEventListener('error', () => {
      if (isActive() && el.getAttribute('src')) this.emit('error', el.error?.message ?? 'error');
    });
  }

  on(event: EngineEvent, fn: (arg?: any) => void): () => void {
    if (!this.listeners.has(event)) this.listeners.set(event, new Set());
    this.listeners.get(event)!.add(fn);
    return () => this.listeners.get(event)?.delete(fn);
  }
  private emit(event: EngineEvent, arg?: any) { this.listeners.get(event)?.forEach((fn) => fn(arg)); }

  private get current() { return this.decks[this.active]; }
  private get inactive() { return this.decks[1 - this.active]; }
  get element(): HTMLAudioElement { return this.current.el; }
  get currentKey(): string { return this.current.key; }
  get currentTime(): number { return this.current.el.currentTime || 0; }
  get duration(): number { const d = this.current.el.duration; return Number.isFinite(d) ? d : 0; }
  get paused(): boolean { return this.current.el.paused; }

  private static linear(db: number) { return Math.pow(10, db / 20); }

  async resume() { if (this.ctx.state !== 'running') await this.ctx.resume().catch(() => {}); }

  /** Replaces whatever plays with a new track (user choice, previous, skip). */
  async play(track: DeckTrack, startAt = 0, autoplay = true): Promise<void> {
    await this.resume();
    this.transitioning = false;
    this.nearEndSent = false;
    this.inactive.clear();
    const deck = this.current;
    deck.el.pause();
    deck.load(track);
    deck.gain.gain.cancelScheduledValues(this.ctx.currentTime);
    deck.gain.gain.value = AudioEngine.linear(track.gainDb);
    if (startAt > 0) {
      await new Promise<void>((r) => { const done = () => { deck.el.removeEventListener('loadedmetadata', done); r(); }; deck.el.addEventListener('loadedmetadata', done); setTimeout(done, 3000); });
      if (deck.key !== track.key) return;
      deck.el.currentTime = startAt;
    }
    if (autoplay) await deck.el.play().catch((e) => { if (deck.key === track.key && e?.name !== 'AbortError') this.emit('error', String(e)); });
  }

  async toggle(): Promise<void> {
    await this.resume();
    if (!this.current.el.getAttribute('src')) return;
    if (this.current.el.paused) await this.current.el.play().catch(() => {});
    else this.pause();
  }
  async resumePlayback(): Promise<void> { await this.resume(); if (this.current.el.paused && this.current.el.getAttribute('src')) await this.current.el.play().catch(() => {}); }
  pause() {
    this.current.el.pause();
    // A crossfade in progress stops too.
    if (this.transitioning) this.inactive.el.pause();
  }
  stop() { this.decks.forEach((d) => d.clear()); this.transitioning = false; this.nextTrack = null; }
  seek(seconds: number) {
    if (this.transitioning) this.finishTransition();
    this.current.el.currentTime = Math.max(0, Math.min(seconds, this.duration || seconds));
    this.nearEndSent = false;
  }
  setRate(rate: number) { this.decks.forEach((d) => { d.el.playbackRate = rate; }); }
  setVolume(v: number) { this.volume.gain.setTargetAtTime(Math.max(0, Math.min(1, v)) ** 1.6, this.ctx.currentTime, 0.02); }
  setTrackGain(db: number) {
    this.current.gainDb = db;
    if (!this.transitioning) this.current.gain.gain.setTargetAtTime(AudioEngine.linear(db), this.ctx.currentTime, 0.1);
  }

  setEqualizer(enabled: boolean, gains: number[]) {
    const g = enabled ? gains : gains.map(() => 0);
    g.forEach((value, i) => this.bands[i].gain.setTargetAtTime(value, this.ctx.currentTime, 0.03));
    // Headroom: lower the input by the largest boost so the EQ never clips.
    const boost = Math.max(0, ...g);
    this.preamp.gain.setTargetAtTime(AudioEngine.linear(-boost * 0.85), this.ctx.currentTime, 0.03);
  }

  setMono(mono: boolean) {
    const last = this.bands[this.bands.length - 1];
    last.disconnect();
    last.connect(mono ? this.monoNode : this.stereoNode);
  }

  async setOutputDevice(id: string): Promise<boolean> {
    const ctx = this.ctx as AudioContext & { setSinkId?: (id: string) => Promise<void> };
    if (!ctx.setSinkId) return false;
    try { await ctx.setSinkId(id || ''); return true; } catch { return false; }
  }

  /** The song after this one, loaded in advance for a gapless hand-over or crossfade. */
  prepareNext(track: DeckTrack | null) {
    this.nextTrack = track;
    if (this.transitioning) return;
    const deck = this.inactive;
    if (!track) { if (deck.key) deck.clear(); return; }
    if (deck.key !== track.key) { deck.load(track); deck.el.pause(); }
  }

  private tick() {
    const el = this.current.el;
    if (el.paused || !el.getAttribute('src')) return;
    const remaining = this.duration - el.currentTime;
    if (!this.duration || !Number.isFinite(remaining)) return;
    if (remaining < Math.max(15, this.crossfadeSeconds + 4) && !this.nearEndSent) { this.nearEndSent = true; this.emit('nearEnd'); }
    if (this.transitioning || this.mode === 'direct' || !this.nextTrack || this.inactive.key !== this.nextTrack.key) return;
    if (this.mode === 'crossfade') {
      const fade = Math.min(this.crossfadeSeconds, Math.max(1, this.duration / 3));
      if (remaining <= fade) this.handOver(fade);
    } else if (remaining <= 0.06 + this.ctx.baseLatency) {
      this.handOver(0);
    }
  }

  private handOver(fadeSeconds: number) {
    const outgoing = this.current;
    const incoming = this.inactive;
    const now = this.ctx.currentTime;
    const target = AudioEngine.linear(incoming.gainDb);
    this.transitioning = fadeSeconds > 0;
    incoming.el.currentTime = 0;
    incoming.el.playbackRate = outgoing.el.playbackRate;
    if (fadeSeconds > 0) {
      // Equal-power curves keep the loudness constant through the overlap.
      const steps = 32;
      const inCurve = new Float32Array(steps), outCurve = new Float32Array(steps);
      for (let i = 0; i < steps; i++) {
        const x = i / (steps - 1);
        inCurve[i] = Math.sin((x * Math.PI) / 2) * target;
        outCurve[i] = Math.cos((x * Math.PI) / 2) * AudioEngine.linear(outgoing.gainDb);
      }
      incoming.gain.gain.cancelScheduledValues(now);
      incoming.gain.gain.setValueCurveAtTime(inCurve, now, fadeSeconds);
      outgoing.gain.gain.cancelScheduledValues(now);
      outgoing.gain.gain.setValueCurveAtTime(outCurve, now, fadeSeconds);
      window.setTimeout(() => { if (this.transitioning) this.finishTransition(); }, fadeSeconds * 1000 + 80);
    } else {
      incoming.gain.gain.cancelScheduledValues(now);
      incoming.gain.gain.value = target;
    }
    void incoming.el.play().catch(() => {});
    this.active = 1 - this.active;
    this.nextTrack = null;
    this.nearEndSent = false;
    if (fadeSeconds === 0) outgoing.clear();
    this.emit('advance');
  }

  private finishTransition() {
    this.transitioning = false;
    const outgoing = this.inactive;
    outgoing.clear();
    this.current.gain.gain.cancelScheduledValues(this.ctx.currentTime);
    this.current.gain.gain.value = AudioEngine.linear(this.current.gainDb);
  }

  /** 0...1 energy per band for the visualizers. */
  private freq = new Uint8Array(1024);
  bands32(out: Float32Array): Float32Array {
    this.analyser.getByteFrequencyData(this.freq);
    const n = out.length;
    const nyquist = this.ctx.sampleRate / 2;
    for (let i = 0; i < n; i++) {
      // Logarithmic bands from 40 Hz to 16 kHz.
      const lo = 40 * Math.pow(16000 / 40, i / n), hi = 40 * Math.pow(16000 / 40, (i + 1) / n);
      const a = Math.floor((lo / nyquist) * this.freq.length), b = Math.max(a + 1, Math.ceil((hi / nyquist) * this.freq.length));
      let sum = 0;
      for (let j = a; j < b; j++) sum += this.freq[j];
      out[i] = sum / (b - a) / 255;
    }
    return out;
  }

  dispose() { window.clearInterval(this.monitor); this.stop(); void this.ctx.close(); }
}

let engine: AudioEngine | null = null;
export function audioEngine(): AudioEngine {
  if (!engine) engine = new AudioEngine();
  return engine;
}
