import fs from 'node:fs';
import path from 'node:path';
import yazl from 'yazl';
import yauzl from 'yauzl';
import type { BackupOptions, BackupSummary, Song } from '../shared/types';
import { dirs, userData, log, uniquePath } from './paths';
import * as store from './store';
import { musicFolder } from './library';

// One .echobackup file (a zip): every JSON document, artwork and optionally the music.
// Restoring extracts into a staging folder that is applied the next time Echo starts.

const STAGING = () => userData('restore-staging');

export async function create(target: string, options: BackupOptions, onProgress: (f: number) => void): Promise<BackupSummary> {
  store.flush();
  const zip = new yazl.ZipFile();
  const library = store.load<{ songs: Song[] }>('library') ?? { songs: [] };
  const playlists = store.load<any[]>('playlists') ?? [];
  let musicFiles = 0;
  for (const name of fs.readdirSync(dirs.data)) {
    if (name.endsWith('.json')) zip.addFile(path.join(dirs.data, name), 'data/' + name);
  }
  for (const name of fs.readdirSync(dirs.artwork)) zip.addFile(path.join(dirs.artwork, name), 'artwork/' + name, { compress: false });
  if (fs.existsSync(dirs.covers)) for (const name of fs.readdirSync(dirs.covers)) zip.addFile(path.join(dirs.covers, name), 'covers/' + name, { compress: false });
  const files: Record<string, string> = {};
  if (options.includeMusic) {
    for (const song of library.songs) {
      if (!fs.existsSync(song.file)) continue;
      const entry = `music/${song.id}${path.extname(song.file)}`;
      zip.addFile(song.file, entry, { compress: false });
      files[song.id] = path.basename(song.file);
      musicFiles++;
    }
  }
  const summary: BackupSummary = { songs: library.songs.length, playlists: playlists.length, musicFiles, createdAt: Date.now(), app: 'Echo for Windows' };
  zip.addBuffer(Buffer.from(JSON.stringify({ ...summary, files })), 'manifest.json');
  zip.end();
  const totalBytes = estimate(library.songs, options.includeMusic);
  await new Promise<void>((resolve, reject) => {
    const out = fs.createWriteStream(target);
    let written = 0;
    zip.outputStream.on('data', (chunk: Buffer) => { written += chunk.length; if (totalBytes) onProgress(Math.min(0.99, written / totalBytes)); });
    zip.outputStream.pipe(out).on('close', resolve).on('error', reject);
  });
  onProgress(1);
  return summary;
}

function estimate(songs: Song[], music: boolean): number {
  let total = 0;
  const add = (p: string) => { try { total += fs.statSync(p).size; } catch { /* ignore */ } };
  for (const n of fs.readdirSync(dirs.artwork)) add(path.join(dirs.artwork, n));
  if (music) for (const s of songs) add(s.file);
  return total;
}

function open(file: string): Promise<yauzl.ZipFile> {
  return new Promise((resolve, reject) => yauzl.open(file, { lazyEntries: true }, (e, z) => (e || !z ? reject(e) : resolve(z))));
}

export async function inspect(file: string): Promise<BackupSummary> {
  const zip = await open(file);
  return new Promise((resolve, reject) => {
    zip.on('entry', (entry: yauzl.Entry) => {
      if (entry.fileName !== 'manifest.json') return zip.readEntry();
      zip.openReadStream(entry, (e, stream) => {
        if (e || !stream) return reject(e);
        const chunks: Buffer[] = [];
        stream.on('data', (c) => chunks.push(c));
        stream.on('end', () => { zip.close(); try { resolve(JSON.parse(Buffer.concat(chunks).toString('utf8'))); } catch (err) { reject(err); } });
      });
    });
    zip.on('end', () => reject(new Error('backup_invalid')));
    zip.readEntry();
  });
}

export async function stage(file: string, onProgress: (f: number) => void): Promise<BackupSummary> {
  const summary = await inspect(file);
  const staging = STAGING();
  fs.rmSync(staging, { recursive: true, force: true });
  fs.mkdirSync(staging, { recursive: true });
  const zip = await open(file);
  let done = 0;
  await new Promise<void>((resolve, reject) => {
    zip.on('entry', (entry: yauzl.Entry) => {
      const name = entry.fileName;
      // Only the folders a backup contains; never paths outside the staging folder.
      if (!/^(data|artwork|covers|music)\/[^/\\]+$|^manifest\.json$/.test(name) || name.includes('..')) { zip.readEntry(); return; }
      const dest = path.join(staging, name);
      fs.mkdirSync(path.dirname(dest), { recursive: true });
      zip.openReadStream(entry, (e, stream) => {
        if (e || !stream) return reject(e);
        stream.pipe(fs.createWriteStream(dest)).on('close', () => { onProgress(Math.min(0.99, ++done / Math.max(1, zip.entryCount))); zip.readEntry(); });
      });
    });
    zip.on('end', resolve);
    zip.on('error', reject);
    zip.readEntry();
  });
  onProgress(1);
  return summary;
}

/** Runs before the window opens. Returns true when a backup was restored. */
export function applyStaged(): boolean {
  const staging = STAGING();
  if (!fs.existsSync(path.join(staging, 'manifest.json'))) return false;
  try {
    const manifest = JSON.parse(fs.readFileSync(path.join(staging, 'manifest.json'), 'utf8'));
    for (const folder of ['data', 'artwork', 'covers'] as const) {
      const from = path.join(staging, folder);
      if (!fs.existsSync(from)) continue;
      const to = folder === 'data' ? dirs.data : folder === 'artwork' ? dirs.artwork : dirs.covers;
      fs.rmSync(to, { recursive: true, force: true });
      fs.mkdirSync(to, { recursive: true });
      for (const name of fs.readdirSync(from)) fs.renameSync(path.join(from, name), path.join(to, name));
    }
    // Restored music goes into this PC's music folder; songs point at their new paths.
    const libraryFile = path.join(dirs.data, 'library.json');
    const library = JSON.parse(fs.readFileSync(libraryFile, 'utf8')) as { songs: Song[] };
    const musicDir = path.join(staging, 'music');
    const target = musicFolder();
    for (const song of library.songs) {
      const original = manifest.files?.[song.id] as string | undefined;
      const staged = fs.existsSync(musicDir) ? fs.readdirSync(musicDir).find((n) => n.startsWith(song.id)) : undefined;
      if (staged) {
        const name = path.basename(original ?? staged);
        const ext = path.extname(name);
        const dest = uniquePath(target, path.basename(name, ext), ext);
        fs.renameSync(path.join(musicDir, staged), dest);
        song.file = dest;
      }
    }
    fs.writeFileSync(libraryFile, JSON.stringify(library));
    fs.rmSync(staging, { recursive: true, force: true });
    return true;
  } catch (error) {
    log('restore failed', error);
    fs.rmSync(staging, { recursive: true, force: true });
    return false;
  }
}
