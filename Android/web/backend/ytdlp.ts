import type { OnlineTrack, ToolStatus } from '../../../Windows/shared/types';
import { Native } from '../native';
import { getJSON } from './net';

// yt-dlp on Android (youtubedl-android: Python, yt-dlp and FFmpeg inside the APK),
// called with the same arguments as on Windows.

let counter = 0;
const progressListeners = new Map<string, (progress: number, line: string) => void>();
void Native.addListener('ytdlpProgress', (e) => progressListeners.get(e.id)?.(e.progress, e.line));

export interface RunHandle { id: string; done: Promise<{ exitCode: number; out: string; err: string }>; cancel(): void }

export function run(args: string[], onProgress?: (fraction: number, line: string) => void): RunHandle {
  const id = `echo-${Date.now()}-${++counter}`;
  if (onProgress) progressListeners.set(id, onProgress);
  const done = Native.ytdlpRun({ id, args }).finally(() => progressListeners.delete(id));
  return { id, done, cancel: () => void Native.ytdlpCancel({ id }) };
}

async function runJSON(args: string[]): Promise<any> {
  const r = await run(args).done;
  if (r.exitCode !== 0) throw new Error(cleanError(r.err) || `yt-dlp stopped (${r.exitCode})`);
  const text = r.out.trim();
  const start = text.indexOf('{');
  return JSON.parse(start > 0 ? text.slice(start) : text);
}

export function cleanError(stderr: string): string {
  const lines = (stderr ?? '').split('\n').map((l) => l.trim()).filter((l) => l.startsWith('ERROR') || l.includes('error'));
  return (lines.at(-1) ?? (stderr ?? '').trim().split('\n').at(-1) ?? '').replace(/^ERROR:\s*/, '').slice(0, 300);
}

let version: string | undefined;

export async function status(checkLatest = false): Promise<ToolStatus> {
  const result: ToolStatus = { ytdlp: { available: false }, ffmpeg: { available: true, version: 'youtubedl-android' } };
  try {
    version = (await Native.ytdlpStatus()).version || undefined;
    result.ytdlp = { available: !!version, version };
  } catch { /* still unpacking on first start */ }
  if (checkLatest) {
    try { result.ytdlp.latest = (await getJSON('https://api.github.com/repos/yt-dlp/yt-dlp/releases/latest')).tag_name; } catch { /* offline */ }
  }
  return result;
}

export async function update(): Promise<ToolStatus> {
  await Native.ytdlpUpdate();
  return status(true);
}

/** Plain YouTube search, used when YouTube Music has no result. */
export async function searchYouTube(query: string, limit = 20): Promise<OnlineTrack[]> {
  const json = await runJSON([`ytsearch${limit}:${query}`, '--flat-playlist', '-J', '--no-warnings']);
  return (json.entries ?? []).filter((e: any) => e?.id).map((e: any): OnlineTrack => ({
    provider: 'youtube', id: e.id, title: e.title ?? '', artist: e.channel ?? e.uploader ?? '', artists: [],
    artwork: `https://i.ytimg.com/vi/${e.id}/hqdefault.jpg`, durationMS: Math.round((e.duration ?? 0) * 1000), isVideo: true,
  }));
}

/** Metadata for any URL yt-dlp supports (YouTube, SoundCloud, Bandcamp, ...). */
export async function probe(url: string): Promise<{ id: string; title: string; artist: string; album?: string; duration: number; thumbnail?: string; entries?: { id: string; url: string; title: string; artist: string; duration: number }[]; playlistTitle?: string }> {
  const j = await runJSON([url, '-J', '--flat-playlist', '--no-warnings']);
  if (Array.isArray(j.entries)) {
    return {
      id: j.id, title: j.title ?? '', artist: j.uploader ?? j.channel ?? '', duration: 0, playlistTitle: j.title,
      thumbnail: j.thumbnails?.at?.(-1)?.url,
      entries: j.entries.filter((e: any) => e).map((e: any) => ({ id: e.id, url: e.url ?? e.webpage_url ?? e.id, title: e.title ?? '', artist: e.uploader ?? e.channel ?? '', duration: e.duration ?? 0 })),
    };
  }
  return { id: j.id, title: j.track ?? j.title ?? '', artist: j.artist ?? j.creator ?? j.uploader ?? j.channel ?? '', album: j.album, duration: j.duration ?? 0, thumbnail: j.thumbnail };
}

/** A value inside yt-dlp's --postprocessor-args, which yt-dlp splits like a shell. */
function quote(value: string): string {
  return '"' + value.replace(/\\/g, '\\\\').replace(/"/g, '\\"') + '"';
}

/**
 * Downloads the best audio and converts it to a tagged MP3 named `baseName`.mp3 in `folder`.
 * Reports 0...1 while downloading; resolves with the file path.
 */
export function downloadMP3(source: string, folder: string, bitrate: number, tags: Record<string, string | undefined>, onProgress: (fraction: number) => void, baseName: string): { done: Promise<string>; cancel(): void } {
  const url = /^[\w-]{11}$/.test(source) ? `https://music.youtube.com/watch?v=${source}` : source;
  const metadata = Object.entries(tags).filter(([, v]) => v).map(([k, v]) => `-metadata ${quote(`${k}=${v}`)}`).join(' ');
  const args = [
    url, '-f', 'bestaudio[ext=m4a]/bestaudio/best', '--no-playlist', '--no-part', '--newline', '--no-warnings', '--no-mtime',
    '-x', '--audio-format', 'mp3', '--audio-quality', `${bitrate}K`,
    '--ppa', `ExtractAudio+ffmpeg_o:-id3v2_version 3 -write_id3v1 1 ${metadata}`,
    '-o', `${folder}/${baseName.replace(/%/g, '%%')}.%(ext)s`, '--print', 'after_move:filepath', '--no-simulate',
    '--retries', '5', '--fragment-retries', '5', '--extractor-retries', '3',
  ];
  const handle = run(args, (progress) => { if (progress >= 0) onProgress(Math.min(1, progress / 100)); });
  const done = handle.done.then((r) => {
    if (r.exitCode === -2) throw new Error('cancelled');
    const file = r.out.split('\n').map((l) => l.trim()).filter((l) => l.startsWith('/')).at(-1);
    if (r.exitCode === 0 && file) return file;
    throw new Error(cleanError(r.err) || `yt-dlp stopped (${r.exitCode})`);
  });
  return { done, cancel: handle.cancel };
}
