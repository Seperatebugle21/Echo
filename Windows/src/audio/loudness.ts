// EBU R128 / ITU-R BS.1770 integrated loudness. Each song is measured once in the
// background and played at about -14 LUFS, like the iOS app.

export const TARGET_LUFS = -14;

export function normalizationGain(lufs: number | undefined, peakDb: number | undefined): number {
  if (lufs == null || !Number.isFinite(lufs)) return 0;
  let gain = TARGET_LUFS - lufs;
  // Never push the loudest sample above -1 dBFS.
  if (peakDb != null && Number.isFinite(peakDb)) gain = Math.min(gain, -1 - peakDb);
  return Math.max(-14, Math.min(8, gain));
}

/** Biquad coefficients of the K-weighting filters for any sample rate (BS.1770-4 annex). */
function kWeighting(rate: number) {
  // Stage 1: high shelf (+4 dB around 1.68 kHz).
  let f0 = 1681.974450955533, G = 3.999843853973347, Q = 0.7071752369554196;
  let K = Math.tan((Math.PI * f0) / rate);
  const Vh = Math.pow(10, G / 20), Vb = Math.pow(Vh, 0.4996667741545416);
  let a0 = 1 + K / Q + K * K;
  const shelf = { b0: (Vh + (Vb * K) / Q + K * K) / a0, b1: (2 * (K * K - Vh)) / a0, b2: (Vh - (Vb * K) / Q + K * K) / a0, a1: (2 * (K * K - 1)) / a0, a2: (1 - K / Q + K * K) / a0 };
  // Stage 2: RLB high-pass at 38 Hz.
  f0 = 38.13547087602444; Q = 0.5003270373238773;
  K = Math.tan((Math.PI * f0) / rate);
  a0 = 1 + K / Q + K * K;
  const hp = { b0: 1, b1: -2, b2: 1, a1: (2 * (K * K - 1)) / a0, a2: (1 - K / Q + K * K) / a0 };
  return [shelf, hp];
}

export function measure(channels: Float32Array[], rate: number): { lufs: number; peak: number } {
  const filters = kWeighting(rate);
  const block = Math.round(rate * 0.4), hop = Math.round(rate * 0.1);
  const length = channels[0]?.length ?? 0;
  let peak = 0;
  const squares: Float64Array[] = [];
  for (const data of channels.slice(0, 2)) {
    const out = new Float64Array(Math.ceil(length / hop));
    let x1 = 0, x2 = 0, y1 = 0, y2 = 0, z1 = 0, z2 = 0, w1 = 0, w2 = 0;
    const [s, h] = filters;
    let acc = 0, idx = 0;
    for (let i = 0; i < length; i++) {
      const x = data[i];
      const ax = x < 0 ? -x : x;
      if (ax > peak) peak = ax;
      const y = s.b0 * x + s.b1 * x1 + s.b2 * x2 - s.a1 * y1 - s.a2 * y2;
      x2 = x1; x1 = x; y2 = y1; y1 = y;
      const z = h.b0 * y + h.b1 * z1 + h.b2 * z2 - h.a1 * w1 - h.a2 * w2;
      z2 = z1; z1 = y; w2 = w1; w1 = z;
      acc += z * z;
      if ((i + 1) % hop === 0) { out[idx++] = acc; acc = 0; }
    }
    squares.push(out);
  }
  // 400 ms blocks with 75 % overlap, built from 100 ms sums.
  const hops = squares[0]?.length ?? 0;
  const loudness: number[] = [];
  for (let i = 0; i + 4 <= hops; i++) {
    let sum = 0;
    for (const sq of squares) sum += sq[i] + sq[i + 1] + sq[i + 2] + sq[i + 3];
    const mean = sum / block;
    loudness.push(mean);
  }
  const toLUFS = (mean: number) => -0.691 + 10 * Math.log10(mean);
  const absolute = loudness.filter((m) => toLUFS(m) > -70);
  if (!absolute.length) return { lufs: -70, peak: 20 * Math.log10(peak || 1e-9) };
  const relative = toLUFS(absolute.reduce((a, b) => a + b, 0) / absolute.length) - 10;
  const gated = absolute.filter((m) => toLUFS(m) > relative);
  const lufs = toLUFS(gated.reduce((a, b) => a + b, 0) / Math.max(1, gated.length));
  return { lufs: Math.round(lufs * 10) / 10, peak: Math.round(20 * Math.log10(peak || 1e-9) * 10) / 10 };
}

/** Decodes a file and measures it. Runs one song at a time while the app is idle. */
export async function analyze(url: string): Promise<{ lufs: number; peak: number } | null> {
  const response = await fetch(url);
  if (!response.ok) return null;
  const buffer = await response.arrayBuffer();
  // Decoding at 24 kHz is plenty for loudness and needs a quarter of the memory.
  const ctx = new OfflineAudioContext(2, 1, 24000);
  const audio = await ctx.decodeAudioData(buffer);
  const channels = Array.from({ length: Math.min(2, audio.numberOfChannels) }, (_, i) => audio.getChannelData(i));
  // Yield between decode and the measurement loop.
  await new Promise((r) => setTimeout(r, 0));
  return measure(channels, audio.sampleRate);
}
