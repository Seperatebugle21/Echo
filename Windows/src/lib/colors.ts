// Colours from a cover: for the accent, the app background and the ambient glows.

export interface ArtPalette { colors: string[]; accentDark: string; accentLight: string; darkBackground: [string, string]; lightBackground: [string, string]; isDark: boolean }

const cache = new Map<string, Promise<ArtPalette | null>>();

type RGB = [number, number, number];
const hex = ([r, g, b]: RGB) => '#' + [r, g, b].map((v) => Math.round(Math.max(0, Math.min(255, v))).toString(16).padStart(2, '0')).join('');

export function hexToRgb(h: string): RGB {
  const v = parseInt(h.replace('#', ''), 16) || 0;
  return [(v >> 16) & 255, (v >> 8) & 255, v & 255];
}

function toHsl([r, g, b]: RGB): [number, number, number] {
  r /= 255; g /= 255; b /= 255;
  const max = Math.max(r, g, b), min = Math.min(r, g, b);
  const l = (max + min) / 2;
  if (max === min) return [0, 0, l];
  const d = max - min;
  const s = l > 0.5 ? d / (2 - max - min) : d / (max + min);
  const h = max === r ? (g - b) / d + (g < b ? 6 : 0) : max === g ? (b - r) / d + 2 : (r - g) / d + 4;
  return [h / 6, s, l];
}
function fromHsl([h, s, l]: [number, number, number]): RGB {
  if (s === 0) return [l * 255, l * 255, l * 255];
  const q = l < 0.5 ? l * (1 + s) : l + s - l * s, p = 2 * l - q;
  const f = (t: number) => { t = (t + 1) % 1; return t < 1 / 6 ? p + (q - p) * 6 * t : t < 1 / 2 ? q : t < 2 / 3 ? p + (q - p) * (2 / 3 - t) * 6 : p; };
  return [f(h + 1 / 3) * 255, f(h) * 255, f(h - 1 / 3) * 255];
}

export function luminance([r, g, b]: RGB): number {
  const c = (v: number) => { v /= 255; return v <= 0.04045 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4); };
  return 0.2126 * c(r) + 0.7152 * c(g) + 0.0722 * c(b);
}

export function paletteFrom(url: string): Promise<ArtPalette | null> {
  const hit = cache.get(url);
  if (hit) return hit;
  const promise = new Promise<ArtPalette | null>((resolve) => {
    const img = new Image();
    img.crossOrigin = 'anonymous';
    img.onload = () => {
      try {
        const size = 40;
        const canvas = document.createElement('canvas');
        canvas.width = size; canvas.height = size;
        const ctx = canvas.getContext('2d', { willReadFrequently: true })!;
        ctx.drawImage(img, 0, 0, size, size);
        const data = ctx.getImageData(0, 0, size, size).data;
        // Bucket colours by hue/lightness, weighted towards saturated pixels.
        const buckets = new Map<string, { sum: RGB; n: number; w: number }>();
        let avg: RGB = [0, 0, 0];
        for (let i = 0; i < data.length; i += 4) {
          const p: RGB = [data[i], data[i + 1], data[i + 2]];
          avg = [avg[0] + p[0], avg[1] + p[1], avg[2] + p[2]];
          const [h, s, l] = toHsl(p);
          const key = `${Math.round(h * 12)}-${Math.round(l * 4)}-${s > 0.25 ? 1 : 0}`;
          const b = buckets.get(key) ?? { sum: [0, 0, 0] as RGB, n: 0, w: 0 };
          b.sum = [b.sum[0] + p[0], b.sum[1] + p[1], b.sum[2] + p[2]];
          b.n++;
          b.w += 0.4 + s * (1 - Math.abs(l - 0.5));
          buckets.set(key, b);
        }
        const n = data.length / 4;
        avg = [avg[0] / n, avg[1] / n, avg[2] / n];
        const ranked = [...buckets.values()].sort((a, b) => b.w - a.w).map((b) => [b.sum[0] / b.n, b.sum[1] / b.n, b.sum[2] / b.n] as RGB);
        const colors = ranked.slice(0, 5);
        const vivid = ranked.find((c) => toHsl(c)[1] > 0.3 && toHsl(c)[2] > 0.15 && toHsl(c)[2] < 0.85) ?? colors[0] ?? avg;
        const [h, s] = toHsl(vivid);
        const accentDark = hex(fromHsl([h, Math.min(1, Math.max(0.45, s)), 0.62]));
        const accentLight = hex(fromHsl([h, Math.min(1, Math.max(0.5, s)), 0.42]));
        const second = colors[1] ?? vivid;
        const [h2, s2] = toHsl(second);
        resolve({
          colors: colors.map(hex),
          accentDark, accentLight,
          darkBackground: [hex(fromHsl([h, Math.min(0.6, s), 0.17])), hex(fromHsl([h2, Math.min(0.55, s2), 0.09]))],
          lightBackground: [hex(fromHsl([h, Math.min(0.55, s), 0.9])), hex(fromHsl([h2, Math.min(0.5, s2), 0.8]))],
          isDark: luminance(avg) < 0.25,
        });
      } catch { resolve(null); }
    };
    img.onerror = () => resolve(null);
    img.src = url;
  });
  cache.set(url, promise);
  if (cache.size > 80) cache.delete(cache.keys().next().value!);
  return promise;
}
