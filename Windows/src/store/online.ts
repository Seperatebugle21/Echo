import { create } from 'zustand';
import type { OnlineTrack, Song } from '../../shared/types';
import { t } from '../i18n';
import { api, artURL, coverURL, fileURL, on } from '../lib/bridge';
import * as net from '../lib/online';
import { artworkFor, type Friend, type FriendRequest, type InboxItem, type LeaderboardEntry, type LiveRoom, type Profile, type RoomState, type SharedPlaylist, type SharedTrack, type Track, type Discovery } from '../lib/online';
import { libraryIndex, resolveSubject, trackKey, type ShareSubject } from '../lib/share';
import { fold, playlistSongs, useLibrary } from './library';
import { usePlaybackTime, usePlayer } from './player';
import { useFetch } from './fetch';
import { toast } from './ui';

// Echo Online on Android and Windows: the account, friends and what they play, the inbox,
// shared playlists linked to the library, live rooms, the leaderboard and daily discovery.

export const keyOf = (track: { t: string; a: string } | { title: string; artist: string }) =>
  'title' in track ? trackKey(track.title, track.artist) : trackKey(track.t, track.a);

export function trackOf(song: Song, withDuration = false): Track {
  const track: Track = { t: song.title, a: song.artist };
  if (song.album) track.l = song.album;
  if (withDuration && Number.isFinite(song.duration) && song.duration > 0) track.d = Math.round(song.duration);
  if (song.source && (song.source.provider === 'youtube' || song.source.provider === 'youtubeMusic') && song.source.id) track.y = song.source.id;
  return track;
}

export function localSong(track: { t: string; a: string }): Song | undefined {
  const k = trackKey(track.t, track.a);
  const found = libraryIndex().get(k);
  if (found) return found;
  // A song downloaded for a shared playlist track under a slightly different name.
  const lib = useLibrary.getState();
  for (const p of lib.playlists) {
    const id = p.onlineAliases?.[k];
    const song = id ? lib.byId.get(id) : undefined;
    if (song) return song;
  }
  return undefined;
}

/** Title and main artist without "(Official Video)", "[Remastered]", "feat. …", "Artist - " and punctuation. */
export function looseKey(title: string, artist: string): { title: string; artist: string } {
  const clean = (value: string) => fold(value)
    .replace(/\([^)]*\)|\[[^\]]*\]/g, ' ')
    .replace(/\s(feat\.?|ft\.?|featuring)\s.*$/, ' ')
    .replace(/[^\p{L}\p{N}]+/gu, ' ')
    .trim();
  const a = clean(artist.split(/[,&/;]/)[0] ?? artist);
  let t = clean(title);
  if (title.includes(' - ') && a && t.startsWith(a + ' ')) t = t.slice(a.length + 1);
  return { title: t, artist: a };
}

const SUFFIX = /^(\d{4} )?(remaster(ed)?|live|radio edit|edit|official|lyrics?|audio|video|visuali[sz]er|version|mix|mono|stereo|explicit|clean|single|hq|hd)\b/;

export function sameTrack(a: { title: string; artist: string }, b: { title: string; artist: string }): boolean {
  if (!a.title || !b.title) return false;
  const [short, long] = a.title.length <= b.title.length ? [a.title, b.title] : [b.title, a.title];
  // "Song - Remastered 2011", "Song Official Video": the same song; "Stay" and "Stay With Me" are not.
  const titles = a.title === b.title || (short.length >= 2 && long.startsWith(short + ' ') && SUFFIX.test(long.slice(short.length + 1)));
  const artists = !a.artist || !b.artist || a.artist === b.artist || a.artist.includes(b.artist) || b.artist.includes(a.artist);
  return titles && artists;
}

/** Plays a friend's song from this library; false when it is not here. */
export function playTrack(track: Track): boolean {
  const song = localSong(track);
  if (!song) return false;
  usePlayer.getState().playSong(song, [song]);
  return true;
}

/** Downloads songs a friend has and this library does not, through Fetch. */
export async function downloadTracks(tracks: Track[], playlistId?: string): Promise<number> {
  const missing = tracks.map((x, i) => ({ x, i })).filter(({ x }) => !localSong(x));
  if (!missing.length) return 0;
  const online: OnlineTrack[] = missing.map(({ x }) => ({
    provider: 'spotify', id: '', title: x.t, artist: x.a, artists: [], album: x.l, durationMS: x.d ? Math.round(x.d * 1000) : 0,
  }));
  await useFetch.getState().download(online, playlistId ? { playlist: { id: playlistId, offset: 0, positions: missing.map(({ i }) => i) } } : undefined);
  toast(t('online_download_missing', missing.length), 'arrow.down.circle');
  return missing.length;
}

const SYNCED_KEY = 'online-synced';
const NOTIFIED_KEY = 'online-inbox-notified';
const COVER_UPLOADED_KEY = 'online-cover-uploaded';
const COVER_APPLIED_KEY = 'online-cover-applied';

interface OnlineState {
  ready: boolean;
  session: net.Session | null;
  me: Profile | null;
  friends: Friend[];
  requests: FriendRequest[];
  sharedPlaylists: SharedPlaylist[];
  liveRooms: LiveRoom[];
  leaderboard: LeaderboardEntry[];
  discovery: Discovery[];
  inbox: InboxItem[];
  room: RoomState | null;
  roomMissing: Track | null;
  /** A listener's Echo is loading the host's copy of the song. */
  roomStreaming: boolean;
  /** Why the host's song could not go online for listeners. */
  roomStreamError: string | null;
  error: string | null;
  loading: boolean;
  /** Set by a tapped inbox notification. */
  openInbox: boolean;

  init(): Promise<void>;
  signedIn(): void;
  signOut(): void;
  refresh(): Promise<void>;
  loadLeaderboard(days: number): Promise<void>;
  loadDiscovery(): Promise<void>;
  loadInbox(): Promise<void>;
  setUsername(name: string): Promise<void>;
  updateProfile(patch: Partial<Pick<Profile, 'display_name' | 'bio' | 'avatar_color' | 'share_activity' | 'pinned' | 'avatar_url'>>): Promise<void>;
  /** A new profile photo (any image; it goes up small), or null to remove it. */
  setAvatar(image: Blob | null): Promise<void>;
  pin(song: Song): Promise<void>;
  unpin(track: Track): Promise<void>;
  search(q: string): Promise<net.UserResult[]>;
  addFriend(id: string): Promise<string | null>;
  respond(id: string, accept: boolean): Promise<void>;
  stats(person: string, days: number): Promise<net.Stats | null>;
  deliver(subject: ShareSubject, to: string[], message: string): Promise<boolean>;
  markSeen(item: InboxItem): Promise<void>;
  deleteInbox(item: InboxItem): Promise<void>;
  saveAsPlaylist(item: InboxItem): Promise<void>;
  tracks(playlist: string): Promise<SharedTrack[]>;
  share(playlistId: string, asCopy: boolean): Promise<SharedPlaylist | null>;
  createShared(name: string): Promise<SharedPlaylist | null>;
  joinPlaylist(code: string): Promise<boolean>;
  invite(friend: string, playlist: string): Promise<void>;
  leave(playlist: SharedPlaylist): Promise<void>;
  /** The owner renames a shared playlist or changes its description. */
  updateShared(id: string, name: string, description: string): Promise<boolean>;
  /** The owner sets (or with null removes) the cover everyone sees. */
  setSharedCover(id: string, image: Blob | null): Promise<boolean>;
  /** Takes a song out of a shared playlist, for everyone in it. */
  removeSharedTrack(playlist: string, row: SharedTrack): Promise<boolean>;
  /** The owner takes someone out of a shared playlist. */
  removeMember(user: string, playlist: string): Promise<void>;
  syncPlaylists(): Promise<void>;
  createRoom(name: string): Promise<boolean>;
  joinRoom(code: string): Promise<boolean>;
  leaveRoom(): Promise<void>;
  sendMessage(text: string): Promise<void>;
  queueInRoom(song: Song): Promise<void>;
  playInRoom(song: Song, queue?: Song[]): void;
  /** The host plays a playlist for the room; listeners follow every song. */
  playPlaylistInRoom(playlistId: string, shuffled?: boolean): void;
  /** The host lets everyone in the room play, pause and skip. */
  setMembersControl(on: boolean): Promise<void>;
  /** Play, pause, next, previous or seek: on the host's Echo, or asked of it by a listener. */
  roomControl(action: 'play' | 'pause' | 'next' | 'previous' | 'seek', value?: number): Promise<void>;
}

let loop: number | undefined;
let roomLoop: number | undefined;
let tick = 0;
let lastActivity: { key: string; playing: boolean; at: number } | null = null;
let listen: { id: string; played: number; logged: boolean } | null = null;
let lastSync = 0;
let syncing = false;
let lastHostPush = 0;
let synced: Record<string, string[]> = {};
/** Owner: which local cover went up per shared playlist. Member: which online cover is applied. */
let coverUploaded: Record<string, string> = {};
let coverApplied: Record<string, string> = {};
// Live room songs the host put online for listeners who do not have them.
const roomUploads = new Map<string, { stream: string; cover?: string }>();
const roomUploading = new Set<string>();
const roomUploadFailed = new Set<string>();
let roomFiles: string[] = [];
let lastCommand = -1;

/** A streamed room song gets one id per online file. */
function streamSongId(url: string): string {
  let h1 = 0x811c9dc5, h2 = 0x01000193;
  for (let i = 0; i < url.length; i++) {
    const c = url.charCodeAt(i);
    h1 = Math.imul(h1 ^ c, 0x01000193) >>> 0;
    h2 = Math.imul(h2 + c, 0x5bd1e995) >>> 0;
  }
  return `room-${h1.toString(16)}${h2.toString(16)}`;
}

const localCoverKey = (cover?: { kind: string; name?: string }) => (cover && cover.kind !== 'songs' && cover.name ? `${cover.kind}:${cover.name}` : '');
const message = (e: unknown) => (e instanceof Error ? e.message : String(e));

const lower = (id: string) => id.toLowerCase();

export const useOnline = create<OnlineState>((set, get) => {
  const fail = (e: unknown) => set({ error: e instanceof Error ? e.message : String(e) });

  const start = () => {
    stop();
    void get().refresh();
    loop = window.setInterval(() => void background(), 10_000);
    if ('Notification' in window && Notification.permission === 'default' && !(window as any).echo) void Notification.requestPermission().catch(() => {});
  };
  const stop = () => {
    if (loop) window.clearInterval(loop);
    if (roomLoop) window.clearInterval(roomLoop);
    loop = roomLoop = undefined;
  };

  const background = async () => {
    if (!get().session) return;
    tick++;
    await reportPlayback().catch(() => {});
    if (tick % 3 === 0) await get().loadInbox();
    if (tick % 3 === 1) {
      // Newly accepted friends and new requests show up without reopening Online.
      const [friends, requests] = await Promise.all([net.rpc<Friend[]>('echo_friends').catch(() => null), net.rpc<FriendRequest[]>('echo_friend_requests').catch(() => null)]);
      if (friends) useOnline.setState({ friends });
      if (requests) useOnline.setState({ requests });
    }
    if (tick % 6 === 0) await net.rpc('echo_heartbeat').catch(() => {});
    if (Date.now() - lastSync > 90_000 || linkedChanged()) await get().syncPlaylists();
    if (tick % 9 === 0) { const rooms = await net.rpc<LiveRoom[]>('echo_live_rooms').catch(() => null); if (rooms) set({ liveRooms: rooms }); }
  };

  /** What plays goes to friends; every song heard for 30 seconds counts as a listen. */
  const reportPlayback = async () => {
    const player = usePlayer.getState();
    const current = player.current();
    const song = current && !current.podcastEpisodeID ? current : null;
    const playing = player.playing && !!song;
    const duration = usePlaybackTime.getState().duration || song?.duration || 0;
    if (song) {
      if (listen?.id !== song.id) listen = { id: song.id, played: 0, logged: false };
      if (playing) listen.played += 10;
      if (!listen.logged && listen.played >= Math.min(30, Math.max(10, duration * 0.5))) {
        listen.logged = true;
        const body: Record<string, unknown> = { title: song.title, artist: song.artist, seconds: Math.round(Number.isFinite(duration) ? Math.min(Math.max(duration, 0), 1200) : 0) };
        if (song.album) body.album = song.album;
        if (song.genre) body.genre = song.genre;
        await net.rest('listens', { method: 'POST', body, prefer: 'return=minimal' }).catch(() => {});
      }
    }
    const key = song ? keyOf(song) : '';
    const changed = !lastActivity || lastActivity.key !== key || lastActivity.playing !== playing || Date.now() - lastActivity.at > 240_000;
    const session = get().session;
    if (!changed || !session) return;
    lastActivity = { key, playing, at: Date.now() };
    await net.rest('activity?on_conflict=user_id', {
      method: 'POST', prefer: 'resolution=merge-duplicates,return=minimal',
      body: { user_id: lower(session.userId), playing, updated_at: new Date().toISOString(), track: song ? trackOf(song, true) : null },
    });
  };

  const linkedChanged = () => useLibrary.getState().playlists.some((p) => p.onlineId && (synced[p.onlineId] ?? []).join() !== p.songIds.join());
  const saveSynced = () => void api.store.save(SYNCED_KEY, synced).catch(() => {});

  const notify = async (items: InboxItem[]) => {
    const session = get().session;
    if (!session) return;
    const key = `${NOTIFIED_KEY}-${session.userId}`;
    const stored = await api.store.load<number>(key).catch(() => undefined);
    const newest = Math.max(0, ...items.map((x) => x.id));
    // The first look after signing in only sets where "new" starts (also with an empty inbox,
    // or the very first item would never be announced).
    if (typeof stored !== 'number') { void api.store.save(key, newest).catch(() => {}); return; }
    const baseline = stored;
    if (newest > baseline) void api.store.save(key, newest).catch(() => {});
    for (const item of items.filter((x) => !x.seen && x.id > baseline).slice(0, 5)) {
      let body = item.title + (item.subtitle ? ' · ' + item.subtitle : '');
      if (item.tracks.length > 1) body += ' · ' + t('online_notification_songs', item.tracks.length);
      if (item.message) body += `\n“${item.message}”`;
      void api.app.notify(t('online_notification_title', item.sender_name), body).catch(() => {});
    }
  };

  // MARK: Rooms

  const pollRoom = async (id: string) => {
    const state = await net.rpc<RoomState | null>('echo_room', { room: lower(id) }).catch(() => undefined);
    if (state === undefined) return;
    if (!state || !state.active) { leaveLocally(); return; }
    set({ room: state });
    const offset = Date.parse(state.now) - Date.now();
    if (state.host === get().session?.userId) await pushHost(state, offset);
    else follow(state, offset);
  };

  const livePosition = (state: RoomState, offset: number) =>
    state.playing ? state.position + Math.max(0, (Date.now() + offset - Date.parse(state.updated_at)) / 1000) : state.position;

  const apply = (command: { action: string; value?: number | null }) => {
    const player = usePlayer.getState();
    switch (command.action) {
      case 'play': if (!player.playing && player.current()) player.toggle(); break;
      case 'pause': if (player.playing) player.toggle(); break;
      case 'next': player.next(true); break;
      case 'previous': player.previous(); break;
      case 'seek': if (typeof command.value === 'number') player.seek(Math.max(0, command.value)); break;
    }
  };

  /** Puts a song online for the room: as it is, or smaller when it is lossless, with its cover. */
  const prepareRoomStream = (song: Song) => {
    if (song.podcastEpisodeID || /^https?:\/\//.test(song.file) || song.id.startsWith('room-')) return;
    if (roomUploads.has(song.id) || roomUploading.has(song.id) || roomUploadFailed.has(song.id)) return;
    roomUploading.add(song.id);
    void (async () => {
      let prepared: { file: string; ext: string; mime: string; temporary: boolean } | null = null;
      try {
        prepared = await api.online.prepareAudio(song.file);
        const response = await fetch(fileURL(prepared.file));
        if (!response.ok) throw new Error(t('online_error_server'));
        const data = await response.blob();
        const base = `room/${song.id.toLowerCase().replace(/[^a-z0-9-]/g, '')}`;
        const stream = await net.upload(`${base}.${prepared.ext}`, data, prepared.mime);
        roomFiles.push(`${base}.${prepared.ext}`);
        let cover: string | undefined;
        const art = artURL(song.id, song.artwork, 'large');
        if (art) {
          try {
            const jpeg = await net.squareJPEG(await (await fetch(art)).blob(), net.ROOM_COVER_SIDE);
            if (jpeg) { cover = await net.upload(`${base}.jpg`, jpeg, 'image/jpeg'); roomFiles.push(`${base}.jpg`); }
          } catch { /* the song goes without its cover */ }
        }
        roomUploads.set(song.id, { stream, cover });
        set({ roomStreamError: null });
        lastHostPush = 0;
      } catch (e) {
        roomUploadFailed.add(song.id);
        set({ roomStreamError: message(e) });
      } finally {
        roomUploading.delete(song.id);
        if (prepared?.temporary) void api.online.discardAudio(prepared.file).catch(() => {});
      }
    })();
  };

  /** The host's player is the room: song, play/pause and position go up when they change. */
  const pushHost = async (state: RoomState, offset: number) => {
    // Listeners' requests (when the host allows them), each carried out once.
    if (state.commands) {
      if (lastCommand < 0) {
        lastCommand = Math.max(0, ...state.commands.map((c) => c.id));
      } else {
        const fresh = state.commands.filter((c) => c.id > lastCommand).sort((a, b) => a.id - b.id);
        for (const command of fresh) { apply(command); lastCommand = command.id; }
        if (fresh.length) await new Promise((r) => setTimeout(r, 400));
      }
    }
    const player = usePlayer.getState();
    const current = player.current();
    const song = current && !current.podcastEpisodeID ? current : null;
    const track = song ? trackOf(song, true) : null;
    if (song && track) {
      // Listeners without the song stream the host's copy; the next one goes online ahead.
      const uploaded = roomUploads.get(song.id);
      if (uploaded) { track.u = uploaded.stream; if (uploaded.cover) track.c = uploaded.cover; } else prepareRoomStream(song);
      const next = player.queue[player.index + 1];
      if (next) prepareRoomStream(next);
    }
    const time = usePlaybackTime.getState().time;
    const drift = Math.abs(livePosition(state, offset) - time);
    const changed = (track ? keyOf(track) : '') !== (state.track ? keyOf(state.track) : '') || (track?.u ?? '') !== (state.track?.u ?? '')
      || player.playing !== state.playing || drift > 3;
    if (!changed && Date.now() - lastHostPush < 20_000) return;
    lastHostPush = Date.now();
    const body: Record<string, unknown> = { playing: player.playing && !!song, position: time, updated_at: new Date(Date.now() + offset).toISOString(), track };
    if (track) {
      const i = state.queue.findIndex((x) => keyOf(x) === keyOf(track));
      if (i >= 0) body.queue = state.queue.filter((_, j) => j !== i);
    }
    await net.rest(`rooms?id=eq.${lower(state.id)}`, { method: 'PATCH', body, prefer: 'return=minimal' }).catch(() => {});
  };

  /** Without the song in the library: the host's copy plays straight from online. */
  const followStream = (state: RoomState, track: Track, stream: string, offset: number) => {
    const player = usePlayer.getState();
    const id = streamSongId(stream);
    const target = livePosition(state, offset);
    if (player.current()?.id === id) {
      set({ roomMissing: null, roomStreaming: player.preparing });
      if (state.playing !== player.playing && !player.preparing) player.toggle();
      if (state.playing && !player.preparing && Math.abs(usePlaybackTime.getState().time - target) > 3) player.seek(target);
      return;
    }
    set({ roomMissing: null });
    if (!state.playing) { set({ roomStreaming: false }); if (player.playing) player.toggle(); return; }
    const song = {
      id, title: track.t, artist: track.a, album: track.l, file: stream, duration: track.d ?? 0, dateAdded: Date.now(),
      remoteArtwork: track.c ?? artworkFor(track),
    } as Song;
    set({ roomStreaming: true });
    player.playSongs([song], 0, { shuffle: false, startAt: target + 1.5 });
  };

  /** A listener plays the host's song from their own library (or else the host's copy), at the host's position. */
  const follow = (state: RoomState, offset: number) => {
    const player = usePlayer.getState();
    if (!state.track) {
      set({ roomMissing: null, roomStreaming: false });
      if (player.playing && !state.playing) player.toggle();
      return;
    }
    const song = localSong(state.track);
    if (!song) {
      if (state.track.u) { followStream(state, state.track, state.track.u, offset); return; }
      set({ roomMissing: state.track, roomStreaming: false });
      if (player.playing) player.toggle();
      return;
    }
    set({ roomMissing: null, roomStreaming: false });
    const target = livePosition(state, offset);
    if (player.current()?.id !== song.id) {
      if (!state.playing) return;
      player.playSongs([song], 0, { shuffle: false, startAt: target + 0.6 });
      return;
    }
    if (state.playing !== player.playing) player.toggle();
    if (state.playing && Math.abs(usePlaybackTime.getState().time - target) > 3) player.seek(target);
  };

  const enterRoom = (id: string) => {
    if (roomLoop) window.clearInterval(roomLoop);
    lastCommand = -1;
    set({ roomStreamError: null, roomStreaming: false });
    void pollRoom(id);
    roomLoop = window.setInterval(() => void pollRoom(id), 2000);
  };
  const leaveLocally = () => {
    if (roomLoop) window.clearInterval(roomLoop);
    roomLoop = undefined;
    set({ room: null, roomMissing: null, roomStreaming: false });
  };

  const saveCovers = () => {
    void api.store.save(COVER_UPLOADED_KEY, coverUploaded).catch(() => {});
    void api.store.save(COVER_APPLIED_KEY, coverApplied).catch(() => {});
  };

  /** The owner's cover goes up when it changes; members take the owner's cover. */
  const syncCover = async (shared: SharedPlaylist) => {
    const lib = useLibrary.getState();
    const local = lib.playlists.find((p) => p.onlineId === shared.id);
    if (!local) return;
    if (shared.owner === get().session?.userId) {
      const key = localCoverKey(local.cover);
      // Nothing recorded yet and no cover here: the online cover may come from the owner's iPhone.
      if (coverUploaded[shared.id] === undefined && !key) { coverUploaded[shared.id] = ''; saveCovers(); return; }
      if (key === (coverUploaded[shared.id] ?? '')) return;
      let image: Blob | null = null;
      if (key) {
        try { image = await (await fetch(coverURL(local.cover?.name ?? ''))).blob(); } catch { return; }
      }
      await uploadCover(shared.id, image, key, true);
    } else if (shared.cover_url && coverApplied[shared.id] !== shared.cover_url) {
      try {
        const response = await fetch(shared.cover_url);
        if (!response.ok) return;
        const data = new Uint8Array(await response.arrayBuffer());
        const name = await api.library.saveCover(`online-${shared.id}-${Date.now()}.jpg`, Array.from(data));
        useLibrary.getState().updatePlaylist(local.id, { cover: { kind: 'custom', name } });
        coverApplied[shared.id] = shared.cover_url;
        saveCovers();
      } catch { /* next time */ }
    } else if (!shared.cover_url && coverApplied[shared.id]) {
      useLibrary.getState().updatePlaylist(local.id, { cover: undefined });
      delete coverApplied[shared.id];
      saveCovers();
    }
  };

  const uploadCover = async (id: string, image: Blob | null, localKey: string, quiet = false): Promise<boolean> => {
    const name = `playlist-${lower(id)}.jpg`;
    try {
      let value: string | null = null;
      const jpeg = image ? await net.squareJPEG(image, net.COVER_SIDE) : null;
      if (jpeg) {
        value = `${await net.upload(name, jpeg, 'image/jpeg')}?v=${Math.floor(Date.now() / 1000)}`;
        coverApplied[id] = value;
      } else {
        await net.removeFiles([name]);
      }
      await net.rest(`shared_playlists?id=eq.${lower(id)}`, { method: 'PATCH', body: { cover_url: value }, prefer: 'return=minimal' });
      coverUploaded[id] = jpeg ? localKey : '';
      saveCovers();
      return true;
    } catch (e) { if (!quiet) fail(e); return false; }
  };

  const sharedList = async () => { const list = await net.rpc<SharedPlaylist[]>('echo_shared_playlists').catch(() => null); if (list) set({ sharedPlaylists: list }); };

  return {
    ready: false, session: null, me: null, friends: [], requests: [], sharedPlaylists: [], liveRooms: [], leaderboard: [], discovery: [], inbox: [],
    room: null, roomMissing: null, roomStreaming: false, roomStreamError: null, error: null, loading: false, openInbox: false,

    async init() {
      net.setTranslator((key) => t(key));
      net.setSignedOutHandler(() => { stop(); set({ session: null, me: null }); });
      synced = (await api.store.load<Record<string, string[]>>(SYNCED_KEY).catch(() => null)) ?? {};
      coverUploaded = (await api.store.load<Record<string, string>>(COVER_UPLOADED_KEY).catch(() => null)) ?? {};
      coverApplied = (await api.store.load<Record<string, string>>(COVER_APPLIED_KEY).catch(() => null)) ?? {};
      const session = await net.loadSession();
      set({ session, ready: true });
      if (session) start();
      // Google and Apple answer through an echo://auth-callback link (Android).
      const finish = (url: string | null) => {
        if (!url) return;
        try { net.finishSignIn(url); get().signedIn(); } catch (e) { fail(e); }
      };
      on('online:auth', (url: string) => finish(url));
      void api.online.pending().then(finish, () => {});
    },

    signedIn() {
      set({ session: net.currentSession(), error: null });
      lastActivity = null;
      start();
    },

    signOut() {
      stop();
      leaveLocally();
      net.signOutLocally();
      set({ session: null, me: null, friends: [], requests: [], sharedPlaylists: [], liveRooms: [], leaderboard: [], discovery: [], inbox: [] });
    },

    async refresh() {
      const session = get().session;
      if (!session) return;
      set({ loading: true });
      try {
        // Every part loads on its own: one that fails no longer leaves the others empty.
        const problems: string[] = [];
        const part = <T,>(name: string, p: Promise<T>) => p.catch((e) => { problems.push(`${name}: ${(e as Error)?.message ?? e}`); return undefined; });
        const [mine, friends, requests, sharedPlaylists, liveRooms] = await Promise.all([
          part('profile', net.rest<Profile[]>(`profiles?id=eq.${lower(session.userId)}&select=*`)),
          part('friends', net.rpc<Friend[]>('echo_friends')), part('requests', net.rpc<FriendRequest[]>('echo_friend_requests')),
          part('playlists', net.rpc<SharedPlaylist[]>('echo_shared_playlists')), part('rooms', net.rpc<LiveRoom[]>('echo_live_rooms')),
        ]);
        const s = get();
        set({
          me: mine?.[0] ?? s.me, friends: friends ?? s.friends, requests: requests ?? s.requests,
          sharedPlaylists: sharedPlaylists ?? s.sharedPlaylists, liveRooms: liveRooms ?? s.liveRooms,
          error: problems.length ? problems.join('\n') : null,
        });
        await get().loadInbox();
        await get().syncPlaylists();
      } catch (e) { fail(e); } finally { set({ loading: false }); }
    },

    async loadLeaderboard(days) {
      const list = await net.rpc<LeaderboardEntry[]>('echo_leaderboard', { days }).catch((e) => { fail(e); return null; });
      if (list) set({ leaderboard: list });
    },

    async loadDiscovery() {
      const list = await net.rpc<Discovery[]>('echo_daily_discovery', { max_count: 60 }).catch((e) => { fail(e); return null; });
      if (!list) return;
      const index = libraryIndex();
      set({ discovery: list.filter((x) => !index.has(trackKey(x.title, x.artist))) });
    },

    async loadInbox() {
      const items = await net.rpc<InboxItem[]>('echo_inbox').catch(() => null);
      if (!items) return;
      set({ inbox: items });
      await notify(items);
    },

    async setUsername(name) {
      const session = get().session;
      if (!session) return;
      const username = name.trim().toLowerCase();
      const free = await net.rpc<boolean>('echo_username_available', { name: username });
      if (!free) throw new net.OnlineError(t('online_username_taken'));
      const patch: Record<string, unknown> = { username };
      if (!get().me?.display_name) patch.display_name = name.trim();
      const [me] = await net.rest<Profile[]>(`profiles?id=eq.${lower(session.userId)}`, { method: 'PATCH', body: patch, prefer: 'return=representation' });
      if (me) set({ me });
    },

    async updateProfile(patch) {
      const session = get().session;
      if (!session) return;
      const body: Record<string, unknown> = { ...patch };
      if (typeof body.display_name === 'string') body.display_name = (body.display_name as string).slice(0, 40);
      if (typeof body.bio === 'string') body.bio = (body.bio as string).slice(0, 160);
      if (Array.isArray(body.pinned)) body.pinned = (body.pinned as Track[]).slice(0, 5);
      try {
        const [me] = await net.rest<Profile[]>(`profiles?id=eq.${lower(session.userId)}`, { method: 'PATCH', body, prefer: 'return=representation' });
        if (me) set({ me });
      } catch (e) { fail(e); }
    },

    async setAvatar(image) {
      try {
        if (image) {
          const jpeg = await net.squareJPEG(image, net.AVATAR_SIDE);
          if (!jpeg) throw new net.OnlineError(t('online_error_server'));
          const url = await net.upload('avatar.jpg', jpeg, 'image/jpeg');
          await get().updateProfile({ avatar_url: `${url}?v=${Math.floor(Date.now() / 1000)}` });
        } else {
          await net.removeFiles(['avatar.jpg']);
          await get().updateProfile({ avatar_url: null });
        }
      } catch (e) { fail(e); }
    },

    async pin(song) {
      const track = trackOf(song);
      const pinned = [track, ...(get().me?.pinned ?? []).filter((x) => keyOf(x) !== keyOf(track))].slice(0, 5);
      await get().updateProfile({ pinned });
    },
    async unpin(track) { await get().updateProfile({ pinned: (get().me?.pinned ?? []).filter((x) => keyOf(x) !== keyOf(track)) }); },

    async search(q) {
      const query = q.trim();
      if (query.length < 2) return [];
      return net.rpc<net.UserResult[]>('echo_search_users', { q: query }).catch(() => []);
    },
    async addFriend(id) {
      const status = await net.rpc<string>('echo_request_friend', { other: lower(id) }).catch((e) => { fail(e); return null; });
      await get().refresh();
      return status;
    },
    async respond(id, accept) {
      await net.rpc('echo_respond_friend', { other: lower(id), accept }).catch(fail);
      await get().refresh();
    },
    stats: (person, days) => net.rpc<net.Stats>('echo_stats', { person: lower(person), days }).catch(() => null),

    // MARK: Inbox

    async deliver(subject, to, message) {
      const resolved = resolveSubject(subject);
      const songs = resolved.songs.slice(0, 500);
      if (!to.length || !songs.length) return false;
      const tracks = songs.map((s) => trackOf(s));
      const note = message.trim().slice(0, 300);
      const rows = to.map((friend) => {
        const row: Record<string, unknown> = { recipient: lower(friend), kind: resolved.kind, title: resolved.name.slice(0, 200) || songs[0].title, tracks };
        if (resolved.subtitle) row.subtitle = resolved.subtitle;
        if (note) row.message = note;
        return row;
      });
      try { await net.rest('inbox', { method: 'POST', body: rows, prefer: 'return=minimal' }); return true; } catch (e) { fail(e); return false; }
    },
    async markSeen(item) {
      if (item.seen) return;
      set({ inbox: get().inbox.map((x) => (x.id === item.id ? { ...x, seen: true } : x)) });
      await net.rest(`inbox?id=eq.${item.id}`, { method: 'PATCH', body: { seen: true }, prefer: 'return=minimal' }).catch(() => {});
    },
    async deleteInbox(item) {
      set({ inbox: get().inbox.filter((x) => x.id !== item.id) });
      await net.rest(`inbox?id=eq.${item.id}`, { method: 'DELETE', prefer: 'return=minimal' }).catch(() => {});
    },
    async saveAsPlaylist(item) {
      const lib = useLibrary.getState();
      const playlist = lib.createPlaylist({ name: item.title });
      const ids = item.tracks.map((x) => localSong(x)?.id).filter((x): x is string => !!x);
      if (ids.length) lib.addToPlaylist(playlist.id, ids);
      await downloadTracks(item.tracks, playlist.id);
    },

    // MARK: Shared playlists

    tracks: (playlist) => net.rest<SharedTrack[]>(`shared_playlist_tracks?playlist_id=eq.${lower(playlist)}&select=*&order=position.asc`).catch(() => []),

    async share(playlistId, asCopy) {
      const lib = useLibrary.getState();
      const playlist = lib.playlists.find((p) => p.id === playlistId);
      if (!playlist) return null;
      const songs = playlistSongs(lib, playlist).filter((s) => !s.podcastEpisodeID);
      const name = playlist.nameKey ? t(playlist.nameKey) : playlist.name;
      try {
        const [row] = await net.rest<{ id: string }[]>('shared_playlists', { method: 'POST', body: { name }, prefer: 'return=representation' });
        if (!row) return null;
        if (songs.length) {
          const base = Date.now() / 1000;
          // Every row needs the same keys ("All object keys must match").
          await net.rest('shared_playlist_tracks', {
            method: 'POST', prefer: 'return=minimal',
            body: songs.map((s, i) => ({ playlist_id: row.id, title: s.title, artist: s.artist, position: base + i, album: s.album ?? null })),
          }).catch(async (e) => {
            // No playlist with only a title: take it away again.
            await net.rest(`shared_playlists?id=eq.${lower(row.id)}`, { method: 'DELETE', prefer: 'return=minimal' }).catch(() => {});
            throw e;
          });
        }
        if (asCopy || playlist.smart) {
          const copy = lib.createPlaylist({ name, cover: playlist.cover, songIds: songs.map((s) => s.id), onlineId: row.id });
          synced[row.id] = copy.songIds;
        } else {
          lib.updatePlaylist(playlist.id, { onlineId: row.id });
          synced[row.id] = songs.map((s) => s.id);
        }
        saveSynced();
        await sharedList();
        return get().sharedPlaylists.find((x) => x.id === row.id) ?? null;
      } catch (e) { fail(e); return null; }
    },

    async createShared(name) {
      const lib = useLibrary.getState();
      const playlist = lib.createPlaylist({ name });
      const shared = await get().share(playlist.id, false);
      if (!shared) lib.deletePlaylist(playlist.id);
      return shared;
    },

    async joinPlaylist(code) {
      const id = await net.rpc<string | null>('echo_join_playlist', { invite: code.trim() }).catch(() => null);
      if (!id) return false;
      await get().refresh();
      return true;
    },

    async invite(friend, playlist) {
      await net.rest('shared_playlist_members', { method: 'POST', body: { playlist_id: lower(playlist), user_id: lower(friend) }, prefer: 'return=minimal' }).catch(fail);
      await sharedList();
    },

    async leave(playlist) {
      const me = get().session?.userId;
      if (!me) return;
      if (playlist.owner === me) await net.rest(`shared_playlists?id=eq.${lower(playlist.id)}`, { method: 'DELETE', prefer: 'return=minimal' }).catch(() => {});
      else await net.rest(`shared_playlist_members?playlist_id=eq.${lower(playlist.id)}&user_id=eq.${lower(me)}`, { method: 'DELETE', prefer: 'return=minimal' }).catch(() => {});
      const lib = useLibrary.getState();
      for (const p of lib.playlists.filter((x) => x.onlineId === playlist.id)) lib.updatePlaylist(p.id, { onlineId: undefined });
      delete synced[playlist.id];
      saveSynced();
      await get().refresh();
    },

    async updateShared(id, name, description) {
      const title = name.trim().slice(0, 100);
      if (!title) return false;
      try {
        await net.rest(`shared_playlists?id=eq.${lower(id)}`, { method: 'PATCH', body: { name: title, description: description.trim().slice(0, 300) }, prefer: 'return=minimal' });
        const lib = useLibrary.getState();
        for (const p of lib.playlists.filter((x) => x.onlineId === id)) lib.updatePlaylist(p.id, { name: title, nameKey: undefined });
        await sharedList();
        return true;
      } catch (e) { fail(e); return false; }
    },

    async setSharedCover(id, image) {
      const lib = useLibrary.getState();
      const local = lib.playlists.find((p) => p.onlineId === id);
      let key = '';
      if (image && local) {
        // The full picture stays in the library; a small copy goes online.
        try {
          const name = await api.library.saveCover(`${crypto.randomUUID()}.jpg`, Array.from(new Uint8Array(await image.arrayBuffer())));
          lib.updatePlaylist(local.id, { cover: { kind: 'custom', name } });
          key = localCoverKey({ kind: 'custom', name });
        } catch { /* only online then */ }
      } else if (!image && local) {
        lib.updatePlaylist(local.id, { cover: undefined });
      }
      const ok = await uploadCover(id, image, key);
      await sharedList();
      return ok;
    },

    async removeSharedTrack(playlist, row) {
      try {
        await net.rest(`shared_playlist_tracks?id=eq.${lower(row.id)}`, { method: 'DELETE', prefer: 'return=minimal' });
      } catch (e) { fail(e); return false; }
      // The library's copy of the playlist follows right away (and the next sync does not put it back).
      const lib = useLibrary.getState();
      const linked = lib.playlists.find((p) => p.onlineId === playlist);
      if (linked) {
        const k = trackKey(row.title, row.artist);
        const id = linked.onlineAliases?.[k] ?? libraryIndex().get(k)?.id;
        if (id && linked.songIds.includes(id)) {
          const songIds = linked.songIds.filter((x) => x !== id);
          const aliases = { ...(linked.onlineAliases ?? {}) };
          delete aliases[k];
          lib.updatePlaylist(linked.id, { songIds, onlineAliases: Object.keys(aliases).length ? aliases : undefined });
          synced[playlist] = songIds;
          saveSynced();
        }
      }
      await sharedList();
      return true;
    },

    async removeMember(user, playlist) {
      await net.rest(`shared_playlist_members?playlist_id=eq.${lower(playlist)}&user_id=eq.${lower(user)}`, { method: 'DELETE', prefer: 'return=minimal' }).catch(fail);
      await sharedList();
    },

    /** Local changes go up, then the server's order becomes the playlist. */
    async syncPlaylists() {
      if (!get().session || syncing) return;
      syncing = true;
      try {
        const index = libraryIndex();
        for (const shared of get().sharedPlaylists) {
          let lib = useLibrary.getState();
          // A linked playlist deleted from the library: leave it (the owner deletes it).
          if (synced[shared.id] && !lib.playlists.some((p) => p.onlineId === shared.id)) {
            delete synced[shared.id];
            saveSynced();
            await get().leave(shared);
            continue;
          }
          const rows = await get().tracks(shared.id);
          const local = lib.playlists.find((p) => p.onlineId === shared.id);
          if (local) {
            // Songs downloaded or matched for a track of this playlist stand for that track, also
            // when their title differs a little: they never go up as new tracks.
            const aliases: Record<string, string> = { ...(local.onlineAliases ?? {}) };
            const aliasOf = new Map(Object.entries(aliases).map(([k, id]) => [id, k] as const));
            const serverKey = (song: Song) => aliasOf.get(song.id) ?? keyOf(song);
            const before = new Set(synced[shared.id] ?? []);
            const added = local.songIds.filter((id) => !before.has(id) && !aliasOf.has(id)).map((id) => lib.byId.get(id)).filter((s): s is Song => !!s);
            const removed = [...before].filter((id) => !local.songIds.includes(id)).map((id) => lib.byId.get(id)).filter((s): s is Song => !!s);
            const serverKeys = new Set(rows.map((r) => trackKey(r.title, r.artist)));
            // Tracks this library does not have yet: a new song that looks like one of them is that track.
            const unmatched = rows.filter((r) => !index.has(trackKey(r.title, r.artist)) && !aliases[trackKey(r.title, r.artist)]);
            const seenFresh = new Set<string>();
            const fresh: Song[] = [];
            let aliased = false;
            for (const song of added) {
              if (serverKeys.has(keyOf(song))) continue;
              const loose = looseKey(song.title, song.artist);
              const i = unmatched.findIndex((r) => sameTrack(looseKey(r.title, r.artist), loose));
              if (i >= 0) {
                aliases[trackKey(unmatched[i].title, unmatched[i].artist)] = song.id;
                aliasOf.set(song.id, trackKey(unmatched[i].title, unmatched[i].artist));
                unmatched.splice(i, 1);
                aliased = true;
              } else if (!seenFresh.has(keyOf(song))) {
                seenFresh.add(keyOf(song));
                fresh.push(song);
              }
            }
            if (aliased) useLibrary.getState().updatePlaylist(local.id, { onlineAliases: aliases });
            if (fresh.length) {
              const startAt = (rows[rows.length - 1]?.position ?? Date.now() / 1000) + 1;
              await net.rest('shared_playlist_tracks', {
                method: 'POST', prefer: 'return=minimal',
                body: fresh.map((s, i) => ({ playlist_id: lower(shared.id), title: s.title, artist: s.artist, position: startAt + i, album: s.album ?? null })),
              }).catch(() => {});
            }
            const removedKeys = new Set(removed.map(serverKey));
            const doomed = rows.filter((r) => removedKeys.has(trackKey(r.title, r.artist))).map((r) => lower(r.id));
            if (doomed.length) await net.rest(`shared_playlist_tracks?id=in.(${doomed.join(',')})`, { method: 'DELETE', prefer: 'return=minimal' }).catch(() => {});
          }
          const latest = await get().tracks(shared.id);
          lib = useLibrary.getState();
          const linked = lib.playlists.find((p) => p.onlineId === shared.id);
          const aliases = linked?.onlineAliases ?? {};
          const seen = new Set<string>();
          const ids = latest.map((r) => {
            const k = trackKey(r.title, r.artist);
            const alias = aliases[k];
            return alias && lib.byId.has(alias) ? alias : index.get(k)?.id;
          }).filter((id): id is string => !!id && !seen.has(id) && !!seen.add(id));
          // Aliases of tracks that left the playlist are forgotten.
          const keys = new Set(latest.map((r) => trackKey(r.title, r.artist)));
          const kept = Object.fromEntries(Object.entries(aliases).filter(([k, id]) => keys.has(k) && lib.byId.has(id)));
          const aliasesChanged = Object.keys(kept).length !== Object.keys(aliases).length;
          if (linked) {
            if (linked.songIds.join() !== ids.join() || linked.name !== shared.name || aliasesChanged) {
              lib.updatePlaylist(linked.id, { songIds: ids, name: shared.name, nameKey: undefined, onlineAliases: Object.keys(kept).length ? kept : undefined });
            }
          } else {
            lib.createPlaylist({ name: shared.name, songIds: ids, onlineId: shared.id });
          }
          synced[shared.id] = ids;
          await syncCover(shared);
        }
        // A playlist that is no longer shared with this account stays as an ordinary playlist.
        if (!get().error) {
          const current = new Set(get().sharedPlaylists.map((x) => x.id));
          const lib = useLibrary.getState();
          for (const p of lib.playlists) {
            if (p.onlineId && !current.has(p.onlineId)) { delete synced[p.onlineId]; lib.updatePlaylist(p.id, { onlineId: undefined }); }
          }
        }
        saveSynced();
      } finally {
        syncing = false;
        lastSync = Date.now();
      }
    },

    // MARK: Live rooms

    async createRoom(name) {
      try {
        const [row] = await net.rest<{ id: string }[]>('rooms', { method: 'POST', body: { name }, prefer: 'return=representation' });
        if (!row) return false;
        enterRoom(row.id);
        return true;
      } catch (e) { fail(e); return false; }
    },
    async joinRoom(code) {
      const id = await net.rpc<string | null>('echo_join_room', { room_code: code.replace(/\D/g, '') }).catch(() => null);
      if (!id) return false;
      enterRoom(id);
      return true;
    },
    async leaveRoom() {
      const { room, session } = get();
      if (room && session) {
        if (room.host === session.userId) {
          await net.rest(`rooms?id=eq.${lower(room.id)}`, { method: 'PATCH', body: { active: false }, prefer: 'return=minimal' }).catch(() => {});
          // The songs put online for listeners go with the room.
          await net.removeFiles(roomFiles);
          roomFiles = [];
          roomUploads.clear();
          roomUploadFailed.clear();
        } else await net.rest(`room_members?room_id=eq.${lower(room.id)}&user_id=eq.${lower(session.userId)}`, { method: 'DELETE', prefer: 'return=minimal' }).catch(() => {});
      }
      leaveLocally();
      const rooms = await net.rpc<LiveRoom[]>('echo_live_rooms').catch(() => null);
      if (rooms) set({ liveRooms: rooms });
    },
    async sendMessage(text) {
      const room = get().room;
      const body = text.trim().slice(0, 500);
      if (!room || !body) return;
      await net.rest('room_messages', { method: 'POST', body: { room_id: lower(room.id), body }, prefer: 'return=minimal' }).catch(fail);
      await pollRoom(room.id);
    },
    async queueInRoom(song) {
      const room = get().room;
      if (!room) return;
      await net.rpc('echo_room_queue', { room: lower(room.id), song: trackOf(song) }).catch(fail);
      await pollRoom(room.id);
    },
    playInRoom(song, queue) {
      const list = queue?.length ? queue : [song];
      const i = list.findIndex((s) => s.id === song.id);
      usePlayer.getState().playSongs(list, Math.max(0, i), { shuffle: false });
      lastHostPush = 0;
    },
    playPlaylistInRoom(playlistId, shuffled = false) {
      const lib = useLibrary.getState();
      const playlist = lib.playlists.find((p) => p.id === playlistId);
      if (!playlist) return;
      const songs = playlistSongs(lib, playlist).filter((s) => !s.podcastEpisodeID);
      if (!songs.length) return;
      usePlayer.getState().playSongs(songs, 0, { shuffle: shuffled });
      lastHostPush = 0;
    },
    async setMembersControl(on) {
      const { room, session } = get();
      if (!room || room.host !== session?.userId) return;
      await net.rest(`rooms?id=eq.${lower(room.id)}`, { method: 'PATCH', body: { members_control: on }, prefer: 'return=minimal' }).catch(fail);
      await pollRoom(room.id);
    },
    async roomControl(action, value) {
      const { room, session } = get();
      if (!room) return;
      if (room.host === session?.userId) {
        apply({ action, value });
        lastHostPush = 0;
        return;
      }
      const params: Record<string, unknown> = { room: lower(room.id), action };
      if (typeof value === 'number') params.value = value;
      const accepted = await net.rpc<boolean>('echo_room_command', params).catch(() => false);
      if (accepted !== true) set({ error: t('online_room_no_control') });
    },
  };
});

/** Whether this account may play, pause and skip in the room it is in. */
export const canControlRoom = (s: OnlineState) => !!s.room && (s.room.host === s.session?.userId || (!!s.room.members_control && s.room.members.some((m) => m.id === s.session?.userId)));

export const unseenInbox = (s: OnlineState) => s.inbox.filter((x) => !x.seen).length;
export const onlineBadge = (s: OnlineState) => s.requests.filter((x) => x.incoming).length + unseenInbox(s);
