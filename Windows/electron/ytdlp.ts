import { spawn, execFile, type ChildProcess } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import type { OnlineTrack, ToolStatus } from '../shared/types';
import { dirs, isWindows, log, resource } from './paths';
import { getBuffer, getJSON } from './net';

// yt-dlp (https://github.com/yt-dlp/yt-dlp, Unlicense) does the downloading, exactly
// like on iOS. On Windows we use the official standalone yt-dlp.exe: it needs no
// Python and can update itself. FFmpeg comes with Echo (ffmpeg-static).

const exeName = isWindows ? 'yt-dlp.exe' : 'yt-dlp';
const releaseAsset = isWindows ? 'yt-dlp.exe' : process.platform === 'darwin' ? 'yt-dlp_macos' : 'yt-dlp_linux';

export function ytdlpPath(): string {
  const own = path.join(dirs.bin, exeName);
  if (fs.existsSync(own)) return own;
  // Copy the bundled build to a writable folder so `yt-dlp -U` can replace it.
  const bundled = resource('bin', exeName);
  if (fs.existsSync(bundled)) {
    try { fs.copyFileSync(bundled, own); fs.chmodSync(own, 0o755); return own; } catch { return bundled; }
  }
  return own;
}

export function ffmpegPath(): string | null {
  try {
    let p: string = require('ffmpeg-static');
    if (!p) return null;
    // Inside the installed app the binary is unpacked next to app.asar.
    p = p.replace('app.asar' + path.sep, 'app.asar.unpacked' + path.sep);
    return fs.existsSync(p) ? p : null;
  } catch {
    return null;
  }
}

function run(file: string, args: string[], timeout = 60000): Promise<string> {
  return new Promise((resolve, reject) => {
    execFile(file, args, { timeout, windowsHide: true, maxBuffer: 64 * 1024 * 1024, encoding: 'utf8' }, (error, stdout, stderr) => {
      if (error) reject(new Error((stderr || error.message).trim().split('\n').slice(-3).join('\n')));
      else resolve(stdout);
    });
  });
}

let cachedVersion: string | undefined;

export async function status(checkLatest = false): Promise<ToolStatus> {
  const p = ytdlpPath();
  const result: ToolStatus = { ytdlp: { available: false, path: p }, ffmpeg: { available: false } };
  if (fs.existsSync(p)) {
    try {
      cachedVersion = (await run(p, ['--version'], 20000)).trim();
      result.ytdlp = { available: true, version: cachedVersion, path: p };
    } catch (error) {
      log('yt-dlp --version failed', error);
    }
  }
  if (checkLatest) {
    try { result.ytdlp.latest = (await getJSON('https://api.github.com/repos/yt-dlp/yt-dlp/releases/latest')).tag_name; } catch { /* offline */ }
  }
  const f = ffmpegPath();
  if (f) {
    result.ffmpeg = { available: true, path: f };
    try { result.ffmpeg.version = (await run(f, ['-version'], 10000)).split('\n')[0].replace(/^ffmpeg version\s+/, '').split(' ')[0]; } catch { /* ignore */ }
  }
  return result;
}

let installing: Promise<void> | null = null;

/** Downloads the latest yt-dlp release from GitHub. */
export function install(): Promise<void> {
  if (installing) return installing;
  installing = (async () => {
    const url = `https://github.com/yt-dlp/yt-dlp/releases/latest/download/${releaseAsset}`;
    log('Downloading yt-dlp from', url);
    const data = await getBuffer(url, { timeout: 180000 });
    if (data.length < 1_000_000) throw new Error('yt-dlp download is incomplete');
    const target = path.join(dirs.bin, exeName);
    const temp = target + '.download';
    fs.writeFileSync(temp, data);
    fs.chmodSync(temp, 0o755);
    fs.renameSync(temp, target);
    cachedVersion = undefined;
  })().finally(() => { installing = null; });
  return installing;
}

export async function ensureInstalled(): Promise<string> {
  const p = ytdlpPath();
  if (!fs.existsSync(p)) await install();
  return ytdlpPath();
}

export async function update(): Promise<ToolStatus> {
  const current = await status(true);
  if (!current.ytdlp.available || (current.ytdlp.latest && current.ytdlp.latest !== current.ytdlp.version)) {
    await install();
  }
  return status(true);
}

/** Plain YouTube search through yt-dlp, used when YouTube Music has no result. */
export async function searchYouTube(query: string, limit = 20): Promise<OnlineTrack[]> {
  const p = await ensureInstalled();
  const out = await run(p, [`ytsearch${limit}:${query}`, '--flat-playlist', '-J', '--no-warnings'], 60000);
  const json = JSON.parse(out);
  return (json.entries ?? []).filter((e: any) => e?.id).map((e: any): OnlineTrack => ({
    provider: 'youtube', id: e.id, title: e.title ?? '', artist: e.channel ?? e.uploader ?? '', artists: [],
    artwork: `https://i.ytimg.com/vi/${e.id}/hqdefault.jpg`, durationMS: Math.round((e.duration ?? 0) * 1000), isVideo: true,
  }));
}

/** Metadata for any URL yt-dlp supports (YouTube, SoundCloud, Bandcamp, ...). */
export async function probe(url: string): Promise<{ id: string; title: string; artist: string; album?: string; duration: number; thumbnail?: string; entries?: { id: string; url: string; title: string; artist: string; duration: number }[]; playlistTitle?: string }> {
  const p = await ensureInstalled();
  const out = await run(p, [url, '-J', '--flat-playlist', '--no-warnings'], 90000);
  const j = JSON.parse(out);
  if (Array.isArray(j.entries)) {
    return {
      id: j.id, title: j.title ?? '', artist: j.uploader ?? j.channel ?? '', duration: 0, playlistTitle: j.title,
      thumbnail: j.thumbnails?.at?.(-1)?.url,
      entries: j.entries.filter((e: any) => e).map((e: any) => ({ id: e.id, url: e.url ?? e.webpage_url ?? e.id, title: e.title ?? '', artist: e.uploader ?? e.channel ?? '', duration: e.duration ?? 0 })),
    };
  }
  return { id: j.id, title: j.track ?? j.title ?? '', artist: j.artist ?? j.creator ?? j.uploader ?? j.channel ?? '', album: j.album, duration: j.duration ?? 0, thumbnail: j.thumbnail };
}

export interface DownloadHandle { child: ChildProcess; done: Promise<string> }

/** Downloads the best audio stream to `folder`; reports 0...1. Resolves with the file path. */
export function downloadAudio(source: string, folder: string, onProgress: (fraction: number) => void): DownloadHandle {
  const p = ytdlpPath();
  const url = /^[\w-]{11}$/.test(source) ? `https://music.youtube.com/watch?v=${source}` : source;
  const args = [
    url, '-f', 'bestaudio[ext=m4a]/bestaudio/best', '--no-playlist', '--no-part', '--newline', '--no-warnings',
    '--progress-template', 'download:ECHO %(progress.downloaded_bytes)s %(progress.total_bytes)s %(progress.total_bytes_estimate)s',
    '-o', path.join(folder, '%(id)s.%(ext)s'), '--print', 'after_move:filepath', '--no-simulate',
    '--retries', '5', '--fragment-retries', '5', '--extractor-retries', '3',
  ];
  const ff = ffmpegPath();
  if (ff) args.push('--ffmpeg-location', path.dirname(ff));
  const child = spawn(p, args, { windowsHide: true });
  let output = '';
  let errors = '';
  const done = new Promise<string>((resolve, reject) => {
    child.stdout.setEncoding('utf8');
    child.stdout.on('data', (chunk: string) => {
      for (const line of chunk.split(/\r?\n/)) {
        const m = line.match(/^ECHO (\S+) (\S+) (\S+)/);
        if (m) {
          const got = Number(m[1]);
          const total = Number(m[2]) || Number(m[3]);
          if (got && total) onProgress(Math.min(1, got / total));
        } else if (line.trim()) output = line.trim();
      }
    });
    child.stderr.setEncoding('utf8');
    child.stderr.on('data', (chunk: string) => { errors = (errors + chunk).slice(-4000); });
    child.on('error', reject);
    child.on('close', (code) => {
      if (code === 0 && output && fs.existsSync(output)) resolve(output);
      else reject(new Error(cleanError(errors) || `yt-dlp stopped (${code})`));
    });
  });
  return { child, done };
}

function cleanError(stderr: string): string {
  const lines = stderr.split('\n').map((l) => l.trim()).filter((l) => l.startsWith('ERROR') || l.includes('error'));
  return (lines.at(-1) ?? stderr.trim().split('\n').at(-1) ?? '').replace(/^ERROR:\s*/, '').slice(0, 300);
}

export function version(): string | undefined { return cachedVersion; }
