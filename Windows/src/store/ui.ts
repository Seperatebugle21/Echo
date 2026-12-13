import { create } from 'zustand';
import type { OnlineAlbum, OnlineArtist, PodcastShow, Song, TrackCollection } from '../../shared/types';
import type { AppTab, HomeSection } from './settings';
import type { SharePayload, ShareSubject } from '../lib/share';

export type Route =
  | { name: 'songs' } | { name: 'albums' } | { name: 'artists' } | { name: 'playlists' } | { name: 'favorites' } | { name: 'favoriteAlbums' }
  | { name: 'recentAdded' } | { name: 'recentPlayed' }
  | { name: 'album'; id: string } | { name: 'artist'; id: string } | { name: 'playlist'; id: string }
  | { name: 'mix'; kind: 'daily' | 'similar' | 'rediscover' }
  | { name: 'smart'; section: HomeSection; title: string; songs?: Song[] }
  | { name: 'onlineAlbum'; album: OnlineAlbum } | { name: 'onlineArtist'; artist: OnlineArtist } | { name: 'onlineCollection'; collection: TrackCollection; kind: string; url?: string }
  | { name: 'podcast'; show: PodcastShow }
  | { name: 'fetchQueue' }
  | { name: 'settings'; page: SettingsPage }
  | { name: 'tab'; tab: AppTab }
  | { name: 'online' } | { name: 'onlineFriend'; id: string } | { name: 'onlineInbox' } | { name: 'onlineInboxItem'; id: number }
  | { name: 'onlineRoom' } | { name: 'onlineShared'; id: string } | { name: 'onlineProfile' } | { name: 'onlineAdd' }
  | { name: 'onlineLeaderboard' } | { name: 'onlineDiscovery' };

export type SettingsPage = 'root' | 'link' | 'linkDevice' | 'linkBrowse' | 'audio' | 'equalizer' | 'customization' | 'appearance' | 'homeLayout' | 'tabBar' | 'lyrics' | 'backup' | 'developer' | 'ai' | 'storage';

export type Sheet =
  | { kind: 'songOptions'; song: Song; context?: Song[]; playlistId?: string; playlistIndex?: number }
  | { kind: 'editSong'; song: Song }
  | { kind: 'playlistPicker'; songs: Song[] }
  | { kind: 'playlistEditor'; playlistId?: string; smart?: boolean; addSongs?: Song[] }
  | { kind: 'songPicker'; playlistId: string }
  | { kind: 'settings' }
  | { kind: 'search' }
  | { kind: 'libraryAdd' }
  | { kind: 'sleepTimer' }
  | { kind: 'output' }
  | { kind: 'lyricsSource'; song: Song }
  | { kind: 'transcript'; episodeId: string }
  | { kind: 'albumMissing'; albumId: string }
  | { kind: 'intelligence' }
  | { kind: 'share'; subject: ShareSubject }
  | { kind: 'shareReceive'; payload?: SharePayload }
  | { kind: 'onlineSend'; subject: ShareSubject }
  | { kind: 'onlineSharePlaylist'; playlistId: string }
  | { kind: 'onlinePhone' }
  | { kind: 'onlineAccountConflict' };

export interface Confirm { title: string; message?: string; confirm: string; destructive?: boolean; cancel?: string; resolve: (ok: boolean) => void }
export interface Toast { id: number; text: string; icon?: string }

interface UIState {
  tab: AppTab;
  stacks: Record<string, Route[]>;
  /** Navigation inside the settings and search sheets. */
  sheetStack: Route[];
  sheets: Sheet[];
  nowPlaying: boolean;
  panel: 'lyrics' | 'queue' | null;
  confirm: Confirm | null;
  toasts: Toast[];
  miniMinimized: boolean;
  setTab(tab: AppTab): void;
  push(route: Route): void;
  pop(): void;
  popToRoot(): void;
  openSheet(sheet: Sheet): void;
  closeSheet(): void;
  closeAllSheets(): void;
  sheetPush(route: Route): void;
  sheetPop(): void;
  openNowPlaying(panel?: 'lyrics' | 'queue' | null): void;
  closeNowPlaying(): void;
  setPanel(panel: 'lyrics' | 'queue' | null): void;
}

export const useUI = create<UIState>((set, get) => ({
  tab: 'home',
  stacks: {},
  sheetStack: [],
  sheets: [],
  nowPlaying: false,
  panel: null,
  confirm: null,
  toasts: [],
  miniMinimized: false,
  setTab(tab) {
    // Selecting the current tab again returns to its first page, like iOS.
    if (tab === get().tab && (get().stacks[tab]?.length ?? 0) > 0) { set({ stacks: { ...get().stacks, [tab]: [] } }); return; }
    set({ tab });
  },
  push(route) {
    if (get().sheets.some((s) => s.kind === 'settings' || s.kind === 'search')) { get().sheetPush(route); return; }
    if (get().nowPlaying) set({ nowPlaying: false });
    const stack = get().stacks[get().tab] ?? [];
    set({ stacks: { ...get().stacks, [get().tab]: [...stack, route] } });
  },
  pop() {
    if (get().sheets.length && get().sheetStack.length) { get().sheetPop(); return; }
    const stack = get().stacks[get().tab] ?? [];
    if (stack.length) set({ stacks: { ...get().stacks, [get().tab]: stack.slice(0, -1) } });
  },
  popToRoot() { set({ stacks: { ...get().stacks, [get().tab]: [] } }); },
  openSheet(sheet) { set({ sheets: [...get().sheets, sheet], sheetStack: sheet.kind === 'settings' || sheet.kind === 'search' ? [] : get().sheetStack }); },
  closeSheet() {
    const sheets = get().sheets.slice(0, -1);
    set({ sheets, sheetStack: sheets.some((s) => s.kind === 'settings' || s.kind === 'search') ? get().sheetStack : [] });
  },
  closeAllSheets() { set({ sheets: [], sheetStack: [] }); },
  sheetPush(route) { set({ sheetStack: [...get().sheetStack, route] }); },
  sheetPop() { set({ sheetStack: get().sheetStack.slice(0, -1) }); },
  openNowPlaying(panel) { set({ nowPlaying: true, panel: panel === undefined ? get().panel : panel }); },
  closeNowPlaying() { set({ nowPlaying: false }); },
  setPanel(panel) { set({ panel }); },
}));

export function confirm(options: Omit<Confirm, 'resolve'>): Promise<boolean> {
  return new Promise((resolve) => useUI.setState({ confirm: { ...options, resolve } }));
}

let toastId = 0;
export function toast(text: string, icon?: string): void {
  const id = ++toastId;
  useUI.setState((s) => ({ toasts: [...s.toasts, { id, text, icon }] }));
  setTimeout(() => useUI.setState((s) => ({ toasts: s.toasts.filter((x) => x.id !== id) })), 2600);
}
