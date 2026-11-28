import { useEffect, useRef } from 'react';
import { audioEngine } from '../audio/engine';
import { usePlayer } from '../store/player';

/** The four bouncing bars of the minimized mini player, driven by the real audio. */
export function EqualizerBars({ size = 30, color = 'currentColor', bars = 4 }: { size?: number; color?: string; bars?: number }) {
  const ref = useRef<HTMLDivElement>(null);
  const playing = usePlayer((s) => s.playing);
  useEffect(() => {
    const el = ref.current;
    if (!el) return;
    const children = [...el.children] as HTMLElement[];
    if (!playing) { children.forEach((c) => (c.style.height = '8px')); return; }
    const data = new Float32Array(12);
    let frame = 0;
    const limits = [[5, 25], [7, 18], [4, 28], [6, 22]];
    const loop = () => {
      audioEngine().bands32(data);
      children.forEach((c, i) => {
        const v = Math.min(1, (data[Math.min(11, 1 + i * 3)] ?? 0) * 1.5);
        const [lo, hi] = limits[i % limits.length];
        c.style.height = `${(lo + (hi - lo) * v) * (size / 30)}px`;
      });
      frame = requestAnimationFrame(loop);
    };
    loop();
    return () => cancelAnimationFrame(frame);
  }, [playing, size]);
  return (
    <div ref={ref} style={{ width: size, height: size, display: 'flex', alignItems: 'center', justifyContent: 'center', gap: 4 * (size / 30) }} aria-hidden>
      {Array.from({ length: bars }, (_, i) => <span key={i} style={{ width: 4 * (size / 30), height: 8, borderRadius: 4, background: color, transition: 'height 0.08s linear' }} />)}
    </div>
  );
}

/** The Home "Now playing" waveform: 32 bands with fast attack and soft release. */
export function Waveform({ height = 34, color = 'currentColor', bands = 32 }: { height?: number; color?: string; bands?: number }) {
  const ref = useRef<HTMLCanvasElement>(null);
  const playing = usePlayer((s) => s.playing);
  useEffect(() => {
    const canvas = ref.current;
    if (!canvas) return;
    const ctx = canvas.getContext('2d')!;
    const data = new Float32Array(bands);
    const levels = new Float32Array(bands).fill(0.08);
    let frame = 0;
    let stopAt = 0;
    const draw = () => {
      const dpr = window.devicePixelRatio || 1;
      const w = canvas.clientWidth, h = canvas.clientHeight;
      if (canvas.width !== Math.round(w * dpr)) { canvas.width = Math.round(w * dpr); canvas.height = Math.round(h * dpr); }
      ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
      ctx.clearRect(0, 0, w, h);
      if (playing) audioEngine().bands32(data); else data.fill(0);
      const gap = 3, bw = Math.max(2, (w - gap * (bands - 1)) / bands);
      ctx.fillStyle = color === 'currentColor' ? getComputedStyle(canvas).color : color;
      let moving = false;
      for (let i = 0; i < bands; i++) {
        const target = Math.max(0.08, Math.min(1, Math.pow(data[i], 1.3) * 1.25));
        levels[i] += (target - levels[i]) * (target > levels[i] ? 0.55 : 0.12);
        if (Math.abs(levels[i] - target) > 0.01) moving = true;
        const bh = Math.max(3, levels[i] * h);
        const x = i * (bw + gap);
        ctx.beginPath();
        ctx.roundRect(x, (h - bh) / 2, bw, bh, bw / 2);
        ctx.fill();
      }
      if (playing || moving || performance.now() < stopAt) frame = requestAnimationFrame(draw);
    };
    stopAt = performance.now() + 600;
    draw();
    return () => cancelAnimationFrame(frame);
  }, [playing, bands, color]);
  return <canvas ref={ref} style={{ width: '100%', height, display: 'block', color }} aria-hidden />;
}
