import type { PodcastEpisode } from '../../../Windows/shared/types';
import { Native } from '../native';
import { safeFileName } from './paths';
export { search, top, feed, transcript } from '../../../Windows/electron/podcasts';

const listeners = new Map<string, (f: number) => void>();
void Native.addListener('downloadProgress', (e) => listeners.get(e.id)?.(e.fraction));

export async function download(episode: PodcastEpisode, onProgress: (f: number) => void): Promise<string> {
  const id = crypto.randomUUID();
  listeners.set(id, onProgress);
  try {
    const ext = (new URL(episode.audioUrl).pathname.match(/\.[a-z0-9]{2,4}$/i)?.[0] ?? '.mp3').toLowerCase();
    const name = safeFileName(episode.id.replace(/[:/]/g, '_')).slice(0, 120) + ext;
    return (await Native.downloadFile({ id, url: episode.audioUrl, name, folder: 'podcast' })).path;
  } finally {
    listeners.delete(id);
  }
}

export async function removeDownload(file: string): Promise<void> {
  await Native.deleteFiles({ paths: [file] });
}
