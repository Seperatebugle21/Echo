// Echo Link protocol 2: the types the PC, the phones (iOS natively, Android through the
// shared interface) and the remote page agree on. See Windows/electron/link.ts.

export interface LinkQueueItem { id: string; title: string; artist: string; album?: string; duration?: number; artwork?: number }

/** What plays on one side, as the other side sees it. */
export interface LinkPlayer {
  playing: boolean;
  hasSong: boolean;
  songId?: string;
  title?: string;
  artist?: string;
  album?: string;
  /** Artwork revision of the PC song (0 or missing: none). */
  artwork?: number;
  /** Phones: a small cover of the current song as a data URL, sent once per song. */
  artworkData?: string;
  position?: number;
  duration?: number;
  volume?: number;
  /** False when the other side cannot change its volume (iPhone). */
  canVolume?: boolean;
  shuffle?: boolean;
  repeat?: string;
  favorite?: boolean;
  /** The current song and what comes after it. */
  queue?: LinkQueueItem[];
  /** Absolute position of queue[0] (the current song) in the whole queue. */
  queueStart?: number;
  /** Songs before the current one, oldest first; history[history.length - 1] is right before the current song. */
  history?: LinkQueueItem[];
  /** Length of the whole queue. */
  queueTotal?: number;
  index?: number;
}

export interface LinkDeviceSong { id: string; title: string; artist: string; album?: string; duration?: number; hasArtwork?: boolean }
export interface LinkDevicePlaylist { id: string; name: string; songIds: string[] }
export interface LinkDeviceLibrary { revision: string; songs: LinkDeviceSong[]; playlists: LinkDevicePlaylist[]; favorites: string[] }

export interface LinkTransfer { direction: 'toPC' | 'toPhone'; done: number; total: number; current: string; added: number; skipped: number; failed: number }

/** Player commands understood by both sides (POST /api/player and `player` jobs). */
export type LinkPlayerCommand =
  | { action: 'toggle' | 'play' | 'pause' | 'next' | 'previous' | 'shuffle' | 'repeat' | 'clearUpNext' }
  | { action: 'seek' | 'volume'; value: number }
  | { action: 'jump' | 'removeFromQueue'; index: number; songId?: string }
  | { action: 'moveInQueue'; from: number; to: number; songId?: string }
  | { action: 'playSongs'; ids: string[]; index?: number; shuffle?: boolean; position?: number; play?: boolean }
  | { action: 'playNext' | 'addToQueue'; ids: string[] }
  | { action: 'playPlaylist'; id: string; shuffle?: boolean }
  | { action: 'favorite'; id?: string; on: boolean };

/** Work the PC asks of a phone: the phone picks these up from GET /api/device/inbox. */
export type LinkJob =
  | ({ jobId: string; type: 'player' } & LinkPlayerCommand)
  /** Download these PC songs (ids on the PC); then make the playlist from them. */
  | { jobId: string; type: 'receive'; songIds: string[]; playlist?: { name: string; songIds: string[] }; favorites?: string[] }
  /** Upload these phone songs (ids on the phone); then send the playlist. */
  | { jobId: string; type: 'send'; songIds: string[]; playlist?: { name: string; songIds: string[] } }
  /** Continue what plays on the PC on the phone. */
  | { jobId: string; type: 'handoff'; songs: { title: string; artist: string }[]; position: number; playing: boolean }
  | { jobId: string; type: 'cancel' };

export type LinkJobInput = LinkJob extends infer J ? (J extends { jobId: string } ? Omit<J, 'jobId'> : never) : never;

/** A paired phone as the PC's interface shows it. */
export interface LinkDeviceInfo {
  id: string;
  name: string;
  pairedAt: number;
  lastSeen: number;
  online: boolean;
  platform?: string;
  player?: LinkPlayer;
  transfer?: LinkTransfer | null;
  librarySongs?: number;
  libraryRevision?: string;
}

export function linkKey(title: string | undefined, artist: string | undefined): string {
  // The same as normalizeKey in electron/library.ts.
  const clean = (v: string | undefined) => (v ?? '').normalize('NFKD').replace(/[\u0300-\u036f]/g, '').toLowerCase()
    .replace(/\(.*?\)|\[.*?\]/g, ' ').replace(/[^a-z0-9\u00c0-\uffff]+/g, ' ').trim();
  return clean(title) + '|' + clean(artist);
}
