import { useUI } from '../../store/ui';

// The Now Playing transition, as on iOS: the surface grows out of the mini player
// while the cover flies from the capsule to its place, and both follow the finger
// when it is dragged open or closed.
//
// Everything that moves is a transform or an opacity, played with the Web
// Animations API. The browser hands those to the compositor, so the motion stays
// smooth on a phone even while the page underneath is busy. The surface is a
// scaled, clipping layer; the layer inside it is scaled back, so the backdrop and
// the controls keep their real size and are revealed from the top, like on iOS.
// The springs are baked into the keyframes.

interface Box { left: number; top: number; width: number; height: number }
interface Curve { at(t: number): number; duration: number }

const clamp = (v: number) => Math.min(1, Math.max(0, v));
const box = (r: DOMRect): Box => ({ left: r.left, top: r.top, width: r.width, height: r.height });

/** SwiftUI's spring(response:dampingFraction:), from rest. */
function spring(response: number, damping: number): Curve {
  const w = (2 * Math.PI) / response, z = damping, wd = w * Math.sqrt(1 - z * z);
  return {
    at: (t) => 1 - Math.exp(-z * w * t) * (Math.cos(wd * t) + ((z * w) / wd) * Math.sin(wd * t)),
    // Logically complete: the last imperceptible settling is left out.
    duration: Math.log(400) / (z * w),
  };
}
const openCurve = spring(0.4, 0.88);
const closeCurve = spring(0.34, 0.92);
const quickCurve: Curve = { at: (t) => clamp(t / 0.12), duration: 0.12 };

export interface MotionElements {
  root: HTMLElement | null;
  inner: HTMLElement | null;
  bg: HTMLElement | null;
  content: HTMLElement | null;
  flyer: HTMLElement | null;
}
export interface MotionOptions { reduceMotion: boolean; fly: boolean; coverScale: number }

interface Geometry { o: Box; W: number; H: number; from?: Box; to?: Box; toRadius: number }
interface Frame { root: string; radius: string; inner: string; bg: number; content: string; contentOpacity: number; flyer?: string; flyerRadius?: string }

export class PlayerMotion {
  /** 0 is the mini player, 1 is Now Playing. */
  p = 0;
  target: 0 | 1 = 0;
  tracking: null | 'open' | 'close' = null;
  private anims: Animation[] = [];
  private run: { from: number; to: number; curve: Curve } | null = null;
  private geo: Geometry | null = null;
  private token = 0;
  private base = 0;

  constructor(
    private els: () => MotionElements,
    private options: () => MotionOptions,
    private onShown: (shown: boolean) => void,
  ) {}

  // MARK: Geometry

  private measure(): Geometry {
    const { root, inner, content } = this.els();
    const W = window.innerWidth, H = window.innerHeight;
    const mini = document.querySelector('[data-mini-player]') as HTMLElement | null;
    const m = mini?.getBoundingClientRect();
    const o = m && m.width > 0 && m.top < H ? box(m) : { left: 16, top: H - 150, width: W - 32, height: 64 };
    const geo: Geometry = { o, W, H, toRadius: 22 };
    const cover = mini?.querySelector('.mini-page:not([style]) .mini-cover') as HTMLElement | null;
    const big = root?.querySelector('.np-cover') as HTMLElement | null;
    const opts = this.options();
    if (opts.fly && cover && big && root && inner && content) {
      // Where the cover rests once Now Playing is fully open.
      root.style.transform = inner.style.transform = content.style.transform = 'none';
      const from = cover.getBoundingClientRect(), to = big.getBoundingClientRect();
      if (from.width > 0 && to.width > 0) {
        geo.from = box(from);
        geo.to = box(to);
        geo.toRadius = 22 * opts.coverScale;
      }
    }
    return geo;
  }

  private frame(p: number): Frame {
    const { o, W, H, from, to, toRadius } = this.geo!;
    const sx = Math.max(0.01, (o.width + (W - o.width) * p) / W);
    const sy = Math.max(0.01, (o.height + (H - o.height) * p) / H);
    const r = Math.max(0, 26 * (1 - p));
    const f: Frame = {
      root: `translate(${o.left * (1 - p)}px, ${o.top * (1 - p)}px) scale(${sx}, ${sy})`,
      radius: `${r / sx}px / ${r / sy}px`,
      inner: `scale(${1 / sx}, ${1 / sy})`,
      bg: clamp(p / 0.15),
      // Controls rise into place while the surface grows.
      content: `translateY(${36 * (1 - p)}px) scale(${0.96 + 0.04 * p})`,
      contentOpacity: clamp((p - 0.08) / 0.27),
    };
    if (from && to) {
      const L = (a: number, b: number) => a + (b - a) * p;
      const w = Math.max(1, L(from.width, to.width)), h = Math.max(1, L(from.height, to.height));
      f.flyer = `translate(${L(from.left, to.left)}px, ${L(from.top, to.top)}px) scale(${w / 100}, ${h / 100})`;
      f.flyerRadius = `${(Math.max(0, L(6, toRadius)) * 100) / w}px`;
    }
    return f;
  }

  private apply(p: number) {
    if (!this.geo) return;
    const { root, inner, bg, content, flyer } = this.els();
    const f = this.frame(p);
    if (root) { root.style.transform = f.root; root.style.borderRadius = f.radius; }
    if (inner) inner.style.transform = f.inner;
    if (bg) bg.style.opacity = String(f.bg);
    if (content) { content.style.transform = f.content; content.style.opacity = String(f.contentOpacity); }
    if (flyer && f.flyer) { flyer.style.transform = f.flyer; flyer.style.borderRadius = f.flyerRadius!; }
  }

  /** Fully open, nothing is transformed: no layers kept alive for nothing. */
  private rest() {
    const { root, inner, bg, content } = this.els();
    if (root) { root.style.transform = 'none'; root.style.borderRadius = '0'; }
    if (inner) inner.style.transform = 'none';
    if (bg) bg.style.opacity = '1';
    if (content) { content.style.transform = 'none'; content.style.opacity = '1'; }
  }

  private setFlying(on: boolean) {
    const { root, flyer } = this.els();
    const fly = on && !!this.geo?.from;
    if (root) root.dataset.fly = fly ? '1' : '';
    if (flyer) flyer.style.visibility = fly ? 'visible' : 'hidden';
  }

  private show() {
    const { root } = this.els();
    if (root) root.style.visibility = 'visible';
    this.onShown(true);
  }

  private hide() {
    const { root } = this.els();
    if (root) root.style.visibility = 'hidden';
    this.setFlying(false);
    this.onShown(false);
  }

  // MARK: Animation

  /** Where the surface is right now, also in the middle of an animation. */
  private current(): number {
    const r = this.run;
    if (!r) return this.p;
    const t = Number(this.anims[0]?.currentTime ?? 0) / 1000;
    return r.from + (r.to - r.from) * r.curve.at(Math.min(t, r.curve.duration));
  }

  private stop() {
    this.p = this.current();
    this.run = null;
    this.token++;
    for (const a of this.anims) a.cancel();
    this.anims = [];
  }

  private prepare() {
    this.stop();
    this.geo = this.measure();
    this.apply(this.p);
    this.show();
    this.setFlying(true);
  }

  animateTo(to: 0 | 1) {
    this.target = to;
    this.tracking = null;
    this.prepare();
    const from = this.p;
    const { root, inner, bg, content, flyer } = this.els();
    if (!root || !inner || !bg || !content) { this.finish(to); return; }
    const curve = this.options().reduceMotion ? quickCurve : to === 1 ? openCurve : closeCurve;
    const D = curve.duration;
    const n = Math.max(2, Math.ceil(D * 90));
    const frames: Frame[] = [];
    for (let i = 0; i <= n; i++) frames.push(this.frame(i === n ? to : from + (to - from) * curve.at((i / n) * D)));
    const timing: KeyframeAnimationOptions = { duration: D * 1000, easing: 'linear', fill: 'forwards' };
    this.anims = [
      root.animate(frames.map((f) => ({ transform: f.root })), timing),
      inner.animate(frames.map((f) => ({ transform: f.inner })), timing),
      bg.animate(frames.map((f) => ({ opacity: f.bg })), timing),
      content.animate(frames.map((f) => ({ transform: f.content, opacity: f.contentOpacity })), timing),
      // The corners are a separate animation, so they cannot hold the transforms back.
      root.animate(frames.map((f) => ({ borderRadius: f.radius })), timing),
    ];
    if (flyer && frames[0].flyer) {
      this.anims.push(
        flyer.animate(frames.map((f) => ({ transform: f.flyer! })), timing),
        flyer.animate(frames.map((f) => ({ borderRadius: f.flyerRadius! })), timing),
      );
    }
    this.run = { from, to, curve };
    const token = this.token;
    this.anims[0].finished.then(() => { if (token === this.token) this.finish(to); }, () => {});
  }

  private finish(to: 0 | 1) {
    this.token++;
    this.run = null;
    this.p = to;
    for (const a of this.anims) a.cancel();
    this.anims = [];
    if (to === 1) this.rest(); else this.apply(0);
    this.setFlying(false);
    if (to === 0) this.hide();
  }

  // MARK: Following the finger

  /** Dragging the mini player up. */
  beginOpen(): boolean {
    if (this.target === 1 || this.tracking || this.run) return false;
    this.tracking = 'open';
    this.prepare();
    return true;
  }

  /** Dragging Now Playing down. */
  beginClose(): boolean {
    if (this.target !== 1 || this.tracking) return false;
    this.tracking = 'close';
    this.prepare();
    this.base = this.p;
    return true;
  }

  move(dy: number) {
    if (!this.tracking || !this.geo) return;
    const travel = Math.max(1, this.geo.o.top);
    this.p = this.tracking === 'open' ? clamp(-dy / travel) : clamp(this.base - dy / travel);
    this.apply(this.p);
  }

  /** `velocity` in px/s, positive downwards. */
  end(velocity: number) {
    const mode = this.tracking;
    this.tracking = null;
    if (mode === 'open') {
      if (velocity < -650 || (velocity <= 650 && this.p > 0.35)) useUI.getState().openNowPlaying();
      else this.animateTo(0);
    } else if (mode === 'close') {
      if (velocity > 650 || (velocity >= -650 && this.p < 0.65)) useUI.getState().closeNowPlaying();
      else this.animateTo(1);
    }
  }

  /** Called when Now Playing goes away while it is shown (no song left). */
  reset() {
    this.stop();
    this.target = 0;
    this.tracking = null;
    this.p = 0;
  }
}

/** The mounted player's motion, for the mini player's drag. */
export const playerMotion: { current: PlayerMotion | null } = { current: null };

/** Speed of a drag from its last samples, in px/s. */
export function dragVelocity(samples: { y: number; t: number }[]): number {
  if (samples.length < 2) return 0;
  const last = samples[samples.length - 1];
  let first = samples[0];
  for (const s of samples) if (last.t - s.t <= 90) { first = s; break; }
  const dt = last.t - first.t;
  return dt > 0 ? ((last.y - first.y) / dt) * 1000 : 0;
}
