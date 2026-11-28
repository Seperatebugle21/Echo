export interface LyricLine { time: number; text: string }

/** Parses LRC: "[mm:ss.xx] text", several stamps per line, offsets and metadata tags. */
export function parseLRC(lrc: string): LyricLine[] {
  const lines: LyricLine[] = [];
  let offset = 0;
  for (const raw of lrc.split(/\r?\n/)) {
    const off = raw.match(/^\[offset:\s*([+-]?\d+)\]/i);
    if (off) { offset = Number(off[1]) / 1000; continue; }
    const stamps = [...raw.matchAll(/\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\]/g)];
    if (!stamps.length) continue;
    const text = raw.replace(/\[[^\]]*\]/g, '').replace(/<\d+:\d+\.\d+>/g, '').trim();
    for (const m of stamps) {
      const frac = m[3] ? Number(m[3]) / Math.pow(10, m[3].length) : 0;
      lines.push({ time: Number(m[1]) * 60 + Number(m[2]) + frac - offset, text });
    }
  }
  lines.sort((a, b) => a.time - b.time);
  // Collapse empty lines into a single musical break.
  return lines.filter((l, i) => l.text || (i > 0 && lines[i - 1].text));
}

export function activeLine(lines: LyricLine[], time: number): number {
  let lo = 0, hi = lines.length - 1, found = -1;
  while (lo <= hi) {
    const mid = (lo + hi) >> 1;
    if (lines[mid].time <= time + 0.15) { found = mid; lo = mid + 1; } else hi = mid - 1;
  }
  return found;
}
