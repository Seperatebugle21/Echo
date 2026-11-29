import { nativeImage } from 'electron';
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { parseFile } from 'music-metadata';
import type { ImportResult, Song } from '../shared/types';
import { dirs, log, safeFileName, uniquePath } from './paths';
import * as store from './store';

export const AUDIO_EXTENSIONS = ['.mp3', '.m4a', '.aac', '.flac', '.wav', '.ogg', '.opus', '.wma', '.aif', '.aiff', '.alac', '.webm', '.mp4'];

export function isAudio(file: string): boolean {
  return AUDIO_EXTENSIONS.includes(path.extname(file).toLowerCase());
}

export function musicFolder(): string {
  const settings = store.load<Record<string, any>>('settings');
  const folder = settings?.musicFolder || path.join(require('electron').app.getPath('music'), 'Echo');
  fs.mkdirSync(folder, { recursive: true });
  return folder;
}

function copyFilesSetting(): boolean {
  const settings = store.load<Record<string, any>>('settings');
  return settings?.copyImports !== false;
}

// MARK: Artwork

export function artworkPath(id: string, size: 'large' | 'small' = 'large'): string {
  return path.join(dirs.artwork, size === 'small' ? `${id}_s.jpg` : `${id}.jpg`);
}

/** Stores a cover as a 1000px and a 300px JPEG. Returns false for data that is not an image. */
export function saveArtwork(id: string, data: Buffer): boolean {
  let image = nativeImage.createFromBuffer(data);
  if (image.isEmpty()) return false;
  const { width, height } = image.getSize();
  // Square covers: crop video thumbnails (16:9) to their centre.
  if (Math.abs(width - height) > 4) {
    const side = Math.min(width, height);
    image = image.crop({ x: Math.round((width - side) / 2), y: Math.round((height - side) / 2), width: side, height: side });
  }
  const side = image.getSize().width;
  const large = side > 1000 ? image.resize({ width: 1000, height: 1000, quality: 'best' }) : image;
  const small = image.resize({ width: Math.min(300, side), height: Math.min(300, side), quality: 'best' });
  fs.writeFileSync(artworkPath(id, 'large'), large.toJPEG(90));
  fs.writeFileSync(artworkPath(id, 'small'), small.toJPEG(86));
  return true;
}

export function removeArtwork(id: string): void {
  for (const size of ['large', 'small'] as const) {
    try { fs.unlinkSync(artworkPath(id, size)); } catch { /* not present */ }
  }
}

export function artworkData(id: string): Buffer | null {
  try { return fs.readFileSync(artworkPath(id, 'large')); } catch { return null; }
}

// MARK: Metadata

export interface ParsedTags {
  title?: string; artist?: string; artists?: string[]; album?: string; albumArtist?: string; genre?: string;
  year?: number; track?: number; disc?: number; duration: number; picture?: Buffer; lyrics?: string; bitrate?: number;
}

export async function readTags(file: string): Promise<ParsedTags> {
  const meta = await parseFile(file, { duration: true, skipCovers: false });
  const c = meta.common;
  const lyricsTag = (c.lyrics ?? [])[0] as unknown;
  let lyrics: string | undefined;
  if (typeof lyricsTag === 'string') lyrics = lyricsTag;
  else if (lyricsTag && typeof lyricsTag === 'object') {
    const t = (lyricsTag as any).text ?? (lyricsTag as any).syncText?.map((s: any) => s.text).join('\n');
    if (typeof t === 'string') lyrics = t;
  }
  return {
    title: c.title?.trim() || undefined,
    artist: c.artist?.trim() || undefined,
    artists: c.artists?.filter(Boolean),
    album: c.album?.trim() || undefined,
    albumArtist: c.albumartist?.trim() || undefined,
    genre: c.genre?.[0]?.trim() || undefined,
    year: c.year && c.year > 1000 ? c.year : undefined,
    track: c.track?.no ?? undefined,
    disc: c.disk?.no ?? undefined,
    duration: meta.format.duration ?? 0,
    picture: c.picture?.[0]?.data ? Buffer.from(c.picture[0].data) : undefined,
    lyrics,
    bitrate: meta.format.bitrate ? Math.round(meta.format.bitrate / 1000) : undefined,
  };
}

/** "Artist - Title.mp3" without tags still becomes a sensible song. */
function guessFromFileName(file: string): { title: string; artist?: string } {
  const base = path.basename(file, path.extname(file)).replace(/_/g, ' ').trim();
  const match = base.match(/^(.+?)\s+[-–—]\s+(.+)$/);
  if (match) return { artist: match[1].trim(), title: match[2].trim() };
  return { title: base };
}

export function normalizeKey(value: string | undefined): string {
  return (value ?? '').normalize('NFKD').replace(/[̀-ͯ]/g, '').toLowerCase()
    .replace(/\(.*?\)|\[.*?\]/g, ' ').replace(/[^a-z0-9À-￿]+/g, ' ').trim();
}

export function splitArtists(artist: string): string[] {
  return artist.split(/\s*(?:,|&|\bfeat\.?|\bft\.?|\bfeaturing\b|\bx\b|;)\s*/i).map((s) => s.trim()).filter(Boolean);
}

// MARK: Import

export async function importFiles(files: string[], existing: Song[], onProgress?: (done: number, total: number) => void, options: { checkDuplicates?: boolean } = {}): Promise<ImportResult> {
  const checkDuplicates = options.checkDuplicates !== false;
  const result: ImportResult = { added: [], duplicates: [], failed: [] };
  const known = new Set(existing.map((s) => `${normalizeKey(s.title)}|${normalizeKey(s.artist)}|${Math.round(s.duration)}`));
  const knownFiles = new Set(existing.map((s) => path.resolve(s.file).toLowerCase()));
  const expanded = expand(files);
  const target = musicFolder();
  let done = 0;
  for (const file of expanded) {
    try {
      if (checkDuplicates && knownFiles.has(path.resolve(file).toLowerCase())) { result.duplicates.push(path.basename(file)); continue; }
      const tags = await readTags(file);
      const guess = guessFromFileName(file);
      const title = tags.title ?? guess.title;
      const artist = tags.artist ?? tags.albumArtist ?? guess.artist ?? 'Unknown Artist';
      const key = `${normalizeKey(title)}|${normalizeKey(artist)}|${Math.round(tags.duration)}`;
      if (checkDuplicates && known.has(key)) { result.duplicates.push(title); continue; }
      known.add(key);
      const id = crypto.randomUUID();
      let destination = file;
      if (copyFilesSetting() && !isInside(file, target)) {
        destination = uniquePath(target, safeFileName(`${artist} - ${title}`), path.extname(file).toLowerCase());
        await fs.promises.copyFile(file, destination);
      }
      const song: Song = {
        id, title, artist,
        artistNames: tags.artists && tags.artists.length > 1 ? tags.artists : undefined,
        file: destination,
        album: tags.album, albumArtist: tags.albumArtist, genre: tags.genre, year: tags.year,
        trackNumber: tags.track, discNumber: tags.disc,
        duration: tags.duration, dateAdded: Date.now(), lyrics: tags.lyrics, bitrate: tags.bitrate,
        source: { provider: 'file' },
      };
      if (tags.picture && saveArtwork(id, tags.picture)) song.artwork = 1;
      result.added.push(song);
    } catch (error) {
      log('import failed', file, error);
      result.failed.push({ file: path.basename(file), error: (error as Error).message });
    } finally {
      onProgress?.(++done, expanded.length);
    }
  }
  return result;
}

function isInside(file: string, folder: string): boolean {
  const rel = path.relative(folder, file);
  return !!rel && !rel.startsWith('..') && !path.isAbsolute(rel);
}

/** Folders are imported recursively. */
function expand(files: string[]): string[] {
  const out: string[] = [];
  const walk = (p: string, depth: number) => {
    let stat: fs.Stats;
    try { stat = fs.statSync(p); } catch { return; }
    if (stat.isDirectory()) {
      if (depth > 8) return;
      for (const entry of fs.readdirSync(p)) walk(path.join(p, entry), depth + 1);
    } else if (isAudio(p)) out.push(p);
  };
  for (const f of files) walk(f, 0);
  return out;
}

/** Deletes the audio file only when it lives in Echo's own music folder. */
export async function deleteSongFiles(songs: Song[]): Promise<void> {
  const folder = musicFolder();
  for (const song of songs) {
    removeArtwork(song.id);
    if (isInside(song.file, folder)) {
      try { await fs.promises.unlink(song.file); } catch { /* already gone */ }
    }
  }
}

export function fileExists(file: string): boolean {
  try { return fs.statSync(file).isFile(); } catch { return false; }
}
