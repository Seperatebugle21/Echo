// Displacement maps for Liquid Glass refraction.
//
// Each glass shape is treated as a slab with a rounded, convex rim (a squircle
// profile). Light passing through the rim is bent towards the inside, so the
// backdrop is pulled outward near the edges – the "lens" look of iOS 26 glass.
// The vector per pixel is stored in R (x) and G (y), 128 = no displacement, and
// SVG's feDisplacementMap applies it to the backdrop.

const cache = new Map<string, string>();

function sdf(x: number, y: number, w: number, h: number, r: number): number {
  const qx = Math.abs(x - w / 2) - (w / 2 - r);
  const qy = Math.abs(y - h / 2) - (h / 2 - r);
  const ox = Math.max(qx, 0), oy = Math.max(qy, 0);
  return Math.hypot(ox, oy) + Math.min(Math.max(qx, qy), 0) - r;
}

/** Height of the rim at t (0 = flat inner area, 1 = outer edge); its slope drives the refraction. */
function slope(t: number): number {
  // Derivative of a convex squircle: gentle inside, steep at the very edge.
  const x = Math.max(0, Math.min(1, t));
  return Math.pow(x, 2.6) * (1 - 0.25 * (1 - x));
}

export function displacementMap(width: number, height: number, radius: number, bezel: number): string {
  // Small maps are scaled up by SVG; the field is smooth so this is invisible and much faster.
  const scale = Math.min(1, 360 / Math.max(width, height));
  const w = Math.max(2, Math.round(width * scale));
  const h = Math.max(2, Math.round(height * scale));
  const r = Math.min(radius * scale, w / 2, h / 2);
  const b = Math.max(1, Math.min(bezel * scale, Math.min(w, h) / 2));
  const key = `${w}x${h}r${r.toFixed(1)}b${b.toFixed(1)}`;
  const hit = cache.get(key);
  if (hit) return hit;
  const canvas = document.createElement('canvas');
  canvas.width = w;
  canvas.height = h;
  const ctx = canvas.getContext('2d')!;
  const image = ctx.createImageData(w, h);
  const data = image.data;
  const e = 0.75;
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      const px = x + 0.5, py = y + 0.5;
      const d = sdf(px, py, w, h, r);
      const i = (y * w + x) * 4;
      let vx = 0, vy = 0;
      const depth = -d;
      if (depth >= 0 && depth < b) {
        // Outward normal from the distance field's gradient.
        const gx = sdf(px + e, py, w, h, r) - sdf(px - e, py, w, h, r);
        const gy = sdf(px, py + e, w, h, r) - sdf(px, py - e, w, h, r);
        const len = Math.hypot(gx, gy) || 1;
        const m = slope(1 - depth / b);
        // Sample from further inside: the rim magnifies the backdrop outward.
        vx = (-gx / len) * m;
        vy = (-gy / len) * m;
      }
      data[i] = 128 + Math.round(vx * 127);
      data[i + 1] = 128 + Math.round(vy * 127);
      data[i + 2] = 128;
      data[i + 3] = 255;
    }
  }
  ctx.putImageData(image, 0, 0);
  const url = canvas.toDataURL('image/png');
  if (cache.size > 120) cache.delete(cache.keys().next().value!);
  cache.set(key, url);
  return url;
}

/** A soft specular map: bright along the top-left rim, fading inward. */
export function specularMap(width: number, height: number, radius: number, bezel: number): string {
  const scale = Math.min(1, 300 / Math.max(width, height));
  const w = Math.max(2, Math.round(width * scale));
  const h = Math.max(2, Math.round(height * scale));
  const r = Math.min(radius * scale, w / 2, h / 2);
  const b = Math.max(1, Math.min(bezel * 0.6 * scale, Math.min(w, h) / 2));
  const key = `s${w}x${h}r${r.toFixed(1)}b${b.toFixed(1)}`;
  const hit = cache.get(key);
  if (hit) return hit;
  const canvas = document.createElement('canvas');
  canvas.width = w; canvas.height = h;
  const ctx = canvas.getContext('2d')!;
  const image = ctx.createImageData(w, h);
  const data = image.data;
  const light = { x: -0.6, y: -0.8 };
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      const px = x + 0.5, py = y + 0.5;
      const d = sdf(px, py, w, h, r);
      const i = (y * w + x) * 4;
      const depth = -d;
      let a = 0;
      if (depth >= 0 && depth < b) {
        const gx = sdf(px + 0.75, py, w, h, r) - sdf(px - 0.75, py, w, h, r);
        const gy = sdf(px, py + 0.75, w, h, r) - sdf(px, py - 0.75, w, h, r);
        const len = Math.hypot(gx, gy) || 1;
        const facing = (gx / len) * light.x + (gy / len) * light.y;
        const rim = Math.pow(1 - depth / b, 3);
        // Light catches the side facing it, and a fainter reflection on the opposite side.
        a = rim * (facing > 0 ? facing : -facing * 0.45);
      }
      data[i] = 255; data[i + 1] = 255; data[i + 2] = 255;
      data[i + 3] = Math.round(Math.min(1, a) * 255);
    }
  }
  ctx.putImageData(image, 0, 0);
  const url = canvas.toDataURL('image/png');
  cache.set(key, url);
  return url;
}
