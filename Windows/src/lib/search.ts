// Forgiving library search: accents, case and word order do not matter, typos in
// longer words are tolerated, and better matches come first.

export function normalize(s: string): string {
  return s.normalize('NFKD').replace(/[̀-ͯ]/g, '').toLowerCase().replace(/[^\p{L}\p{N}]+/gu, ' ').trim();
}

function within1(a: string, b: string): boolean {
  // One edit (insert, delete, substitute or swap two neighbours) between a word and the query token.
  if (Math.abs(a.length - b.length) > 1) return false;
  if (a.length === b.length) {
    const diff: number[] = [];
    for (let k = 0; k < a.length && diff.length < 3; k++) if (a[k] !== b[k]) diff.push(k);
    if (diff.length === 2 && diff[1] === diff[0] + 1 && a[diff[0]] === b[diff[1]] && a[diff[1]] === b[diff[0]]) return true;
  }
  let i = 0, j = 0, edits = 0;
  while (i < a.length && j < b.length) {
    if (a[i] === b[j]) { i++; j++; continue; }
    if (++edits > 1) return false;
    if (a.length > b.length) i++; else if (b.length > a.length) j++; else { i++; j++; }
  }
  return edits + (a.length - i) + (b.length - j) <= 1;
}

export function score(fields: string[], query: string): number {
  const tokens = normalize(query).split(' ').filter(Boolean);
  if (!tokens.length) return 1;
  const texts = fields.map(normalize);
  const words = texts.join(' ').split(' ');
  let total = 0;
  for (const token of tokens) {
    let best = 0;
    texts.forEach((text, fi) => {
      const weight = fi === 0 ? 1.5 : 1;
      if (text === token) best = Math.max(best, 10 * weight);
      else if (text.startsWith(token)) best = Math.max(best, 7 * weight);
      else if (text.includes(' ' + token)) best = Math.max(best, 5 * weight);
      else if (text.includes(token)) best = Math.max(best, 3 * weight);
    });
    if (!best && token.length >= 4 && words.some((w) => within1(w.slice(0, token.length), token) || within1(w, token))) best = 1.5;
    if (!best) return 0;
    total += best;
  }
  return total;
}

export function fuzzyFilter<T>(items: T[], query: string, fields: (item: T) => string[], limit = 2000): T[] {
  const scored: { item: T; s: number; i: number }[] = [];
  items.forEach((item, i) => { const s = score(fields(item), query); if (s > 0) scored.push({ item, s, i }); });
  scored.sort((a, b) => b.s - a.s || a.i - b.i);
  return scored.slice(0, limit).map((x) => x.item);
}
