// Types shared by the main process and the interface.

export interface Song {
  id: string;
  title: string;
  artist: string;
  artistNames?: string[];
  /** Absolute path of the audio file. */
  file: string;
  album?: string;
  albumArtist?: string;
  genre?: string;
  year?: number;
  trackNumber?: number;
  discNumber?: number;
  /** Seconds. */
  duration: number;
  dateAdded: number;
  lastPlayed?: number;
  playCount?: number;
  /** Plays per local day ("2026-11-28": 3), trimmed to the last 120 days. */
  dailyPlays?: Record<string, number>;
  skipCount?: number;
  lyrics?: string;
  syncedLyrics?: string;
  lyricsSource?: string;
  /** Artwork revision; 0 or missing means the song has no artwork. */
  artwork?: number;
  /** Integrated loudness (LUFS) and sample peak (dBFS), measured once in the background. */
  loudness?: number;
  peak?: number;
  source?: { provider: 'youtube' | 'youtubeMusic' | 'spotify' | 'podcast' | 'file'; id?: string; url?: string };
  podcastEpisodeID?: string;
  bitrate?: number;
  /** Optional colours from the cover (hex without #), computed by the interface. */
  colors?: string[];
}

export interface ImportResult {
  added: Song[];
  duplicates: string[];
  failed: { file: string; error: string }[];
}

export interface OnlineArtist { provider: 'youtubeMusic' | 'spotify'; id: string; name: string; artwork?: string }
export interface OnlineAlbum { provider: 'youtubeMusic' | 'spotify'; id: string; title: string; artist: string; artists: OnlineArtist[]; artwork?: string; year?: string }
export interface OnlineTrack {
  provider: 'youtubeMusic' | 'youtube' | 'spotify';
  id: string;
  title: string;
  artist: string;
  artists: OnlineArtist[];
  album?: string;
  artwork?: string;
  durationMS: number;
  year?: string;
  isVideo?: boolean;
}
export interface CatalogResults { tracks: OnlineTrack[]; albums: OnlineAlbum[]; artists: OnlineArtist[]; videos: OnlineTrack[] }
export interface TrackCollection { title: string; artwork?: string; artist?: string; tracks: OnlineTrack[]; skipped: number; kind?: 'album' | 'playlist' | 'track' }
export interface ArtistPage { artist: OnlineArtist; albums: OnlineAlbum[]; singles: OnlineAlbum[]; topSongs: OnlineTrack[] }

export type FetchStatus = 'queued' | 'resolving' | 'downloading' | 'converting' | 'done' | 'failed' | 'cancelled';
export interface FetchItem {
  id: string;
  title: string;
  artist: string;
  album?: string;
  artwork?: string;
  year?: string;
  durationMS?: number;
  /** A YouTube video id, a full URL, or empty to search YouTube Music for title + artist. */
  source?: string;
  status: FetchStatus;
  progress: number;
  error?: string;
  createdAt: number;
  finishedAt?: number;
  songId?: string;
  /** Spotify playlist transfers: where the song belongs once it is downloaded. */
  playlist?: { id: string; position: number; key?: string };
  elapsedMS?: number;
}

export interface FetchSettings { bitrate: 128 | 192 | 320; artwork: boolean; concurrency: number }

export interface ToolStatus { ytdlp: { available: boolean; version?: string; path?: string; latest?: string }; ffmpeg: { available: boolean; path?: string; version?: string } }

export interface LyricsResult { plain?: string; synced?: string; source: string; url?: string }

export interface PodcastShow {
  id: string;
  title: string;
  author: string;
  artwork?: string;
  feedUrl: string;
  genre?: string;
  description?: string;
  episodeCount?: number;
}
export interface PodcastEpisode {
  id: string;
  showId: string;
  title: string;
  description?: string;
  published: number;
  duration: number;
  audioUrl: string;
  artwork?: string;
  transcriptUrl?: string;
  transcriptType?: string;
}
export interface PodcastFeed { show: PodcastShow; episodes: PodcastEpisode[] }

export interface BackupOptions { includeMusic: boolean }
export interface BackupSummary { songs: number; playlists: number; musicFiles: number; createdAt: number; app: string }

export interface PlayerSnapshot { playing: boolean; title?: string; artist?: string; hasSong: boolean }

export interface AppInfo { version: string; platform: string; dataPath: string; musicFolder: string; electron: string; chrome: string; locale: string; restored: boolean }
