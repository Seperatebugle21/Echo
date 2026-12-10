import { execFile } from 'node:child_process';
import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import { dirs, log } from './paths';
import { ffmpegPath } from './ytdlp';

// Echo Online live rooms: the host's song goes online for listeners who do not have it.
// MP3 and AAC go as they are; lossless and other formats become MP3 320 kbps first,
// so a room never streams more than it needs and every Echo can play it.

const MIME: Record<string, string> = {
  mp3: 'audio/mpeg', m4a: 'audio/mp4', mp4: 'audio/mp4', aac: 'audio/aac', flac: 'audio/flac', wav: 'audio/wav',
  ogg: 'audio/ogg', opus: 'audio/ogg', webm: 'audio/webm', aif: 'audio/aiff', aiff: 'audio/aiff', wma: 'audio/x-ms-wma',
};

export interface PreparedAudio { file: string; ext: string; mime: string; temporary: boolean }

function run(file: string, args: string[], timeout: number): Promise<{ ok: boolean; stderr: string }> {
  return new Promise((resolve) => {
    execFile(file, args, { timeout, windowsHide: true, maxBuffer: 16 * 1024 * 1024, encoding: 'utf8' }, (error, _stdout, stderr) => {
      resolve({ ok: !error, stderr: String(stderr ?? '') });
    });
  });
}

/** The audio codec FFmpeg reports for a file ("aac", "alac", ...). */
async function codec(ff: string, file: string): Promise<string> {
  const { stderr } = await run(ff, ['-hide_banner', '-i', file], 20_000);
  return (stderr.match(/Audio:\s*([A-Za-z0-9_]+)/)?.[1] ?? '').toLowerCase();
}

export async function prepareAudio(file: string): Promise<PreparedAudio> {
  const ext = path.extname(file).slice(1).toLowerCase();
  const original: PreparedAudio = { file, ext, mime: MIME[ext] ?? 'application/octet-stream', temporary: false };
  if (ext === 'mp3') return original;
  const ff = ffmpegPath();
  if (!ff) return original;
  if (['m4a', 'mp4', 'aac'].includes(ext) && (await codec(ff, file).catch(() => '')) !== 'alac') return original;
  const out = path.join(dirs.tmp, `room-${crypto.randomUUID()}.mp3`);
  const args = ['-hide_banner', '-nostats', '-y', '-i', file, '-map', '0:a:0', '-vn', '-c:a', 'libmp3lame', '-b:a', '320k', '-ar', '44100', '-ac', '2', out];
  const result = await run(ff, args, 10 * 60_000);
  if (result.ok && fs.existsSync(out) && fs.statSync(out).size > 0) return { file: out, ext: 'mp3', mime: 'audio/mpeg', temporary: true };
  log('room audio conversion failed', file, result.stderr.slice(-500));
  fs.rmSync(out, { force: true });
  return original;
}

/** Removes a converted copy once it is online. */
export function discardAudio(file: string): void {
  const resolved = path.resolve(file);
  if (path.dirname(resolved) !== path.resolve(dirs.tmp) || !path.basename(resolved).startsWith('room-')) return;
  fs.rmSync(resolved, { force: true });
}
