import type { ImportResult, Song } from '../../../Windows/shared/types';
import { Native, log } from '../native';
import { safeFileName } from './paths';

let folder: string | null = null;

export async function musicFolder(): Promise<string> {
  if (!folder) folder = (await Native.info()).musicFolder;
  return folder;
}

/** "name", "name (2)", ... so that `${dir}/${name}${ext}` does not exist yet. */
export async function uniqueFile(dir: string, base: string, ext: string): Promise<string> {
  const candidates = [base, ...Array.from({ length: 30 }, (_, i) => `${base} (${i + 2})`)];
  const { result } = await Native.exists({ paths: candidates.map((c) => `${dir}/${c}${ext}`) });
  const free = candidates.find((_, i) => !result[i]);
  return free ?? `${base} ${Date.now()}`;
}

export function normalizeKey(value: string | undefined): string {
  return (value ?? '').normalize('NFKD').replace(/[̀-ͯ]/g, '').toLowerCase()
    .replace(/\(.*?\)|\[.*?\]/g, ' ').replace(/[^a-z0-9À-￿]+/g, ' ').trim();
}

/** "Artist - Title.mp3" without tags still becomes a sensible song. */
function guessFromFileName(name: string): { title: string; artist?: string } {
  const base = name.replace(/\.[^.]+$/, '').replace(/_/g, ' ').trim();
  const match = base.match(/^(.+?)\s+[-–—]\s+(.+)$/);
  if (match) return { artist: match[1].trim(), title: match[2].trim() };
  return { title: base };
}

function num(v: string | undefined): number | undefined {
  const n = parseInt(v ?? '', 10);
  return Number.isFinite(n) && n > 0 ? n : undefined;
}

/** Imports picked documents (content:// URIs) or files: tags, a copy in Echo's music folder, the cover. */
export async function importFiles(sources: string[], existing: Song[], onProgress?: (done: number, total: number) => void): Promise<ImportResult> {
  const result: ImportResult = { added: [], duplicates: [], failed: [] };
  const known = new Set(existing.map((s) => `${normalizeKey(s.title)}|${normalizeKey(s.artist)}|${Math.round(s.duration)}`));
  let done = 0;
  for (const source of sources) {
    let name = source.split('/').pop() ?? source;
    try {
      const tags = await Native.readTags({ source });
      name = tags.name ?? name;
      const guess = guessFromFileName(name);
      const title = tags.title ?? guess.title;
      const artist = tags.artist ?? tags.albumArtist ?? guess.artist ?? 'Unknown Artist';
      const duration = (Number(tags.duration) || 0) / 1000;
      const key = `${normalizeKey(title)}|${normalizeKey(artist)}|${Math.round(duration)}`;
      if (known.has(key)) { result.duplicates.push(title); continue; }
      known.add(key);
      const id = crypto.randomUUID();
      const imported = await Native.importFile({ source, id, baseName: safeFileName(`${artist} - ${title}`) });
      const artists = artist.split(/\s*(?:;|\/)\s*/).filter(Boolean);
      const year = num(tags.year?.slice(0, 4));
      const song: Song = {
        id, title, artist,
        artistNames: artists.length > 1 ? artists : undefined,
        file: imported.file,
        album: tags.album, albumArtist: tags.albumArtist, genre: tags.genre, year: year && year > 1000 ? year : undefined,
        trackNumber: num(tags.track?.split('/')[0]), discNumber: num(tags.disc?.split('/')[0]),
        duration, dateAdded: Date.now(), bitrate: tags.bitrate ? Math.round(Number(tags.bitrate) / 1000) : undefined,
        source: { provider: 'file' },
      };
      if (imported.artwork) song.artwork = 1;
      result.added.push(song);
    } catch (error) {
      log('import failed', source, error);
      result.failed.push({ file: decodeURIComponent(name), error: (error as Error).message });
    } finally {
      onProgress?.(++done, sources.length);
    }
  }
  return result;
}

export async function deleteSongFiles(songs: Song[]): Promise<void> {
  for (const song of songs) await Native.removeArtwork({ id: song.id }).catch(() => {});
  await Native.deleteFiles({ paths: songs.map((s) => s.file).filter((f) => f && !/^https?:/.test(f)) });
}
