import { create } from 'zustand';
import type { OnlineAlbum, OnlineArtist, PodcastShow, Song, TrackCollection } from '../../shared/types';
import type { AppTab, HomeSection } from './settings';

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
  | { name: 'tab'; tab: AppTab };

export type SettingsPage = 'root' | 'audio' | 'equalizer' | 'customization' | 'appearance' | 'homeLayout' | 'tabBar' | 'lyrics' | 'backup' | 'developer' | 'ai' | 'storage';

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
  | { kind: 'intelligence' };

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
  /** Pages you went back from, for the forward button. */
  forward: Record<string, Route[]>;
  searchQuery: string;
  sidebarCollapsed: boolean;
  rightPanel: boolean;
  setTab(tab: AppTab): void;
  goForward(): void;
  search(query: string): void;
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
  forward: {},
  searchQuery: '',
  sidebarCollapsed: false,
  rightPanel: true,
  setTab(tab) {
    // Selecting the current tab again returns to its first page, like iOS.
    if (tab === get().tab && (get().stacks[tab]?.length ?? 0) > 0) { set({ stacks: { ...get().stacks, [tab]: [] } }); return; }
    set({ tab });
  },
  push(route) {
    if (get().nowPlaying) set({ nowPlaying: false });
    if (get().sheets.length) set({ sheets: [] });
    const stack = get().stacks[get().tab] ?? [];
    const top = stack[stack.length - 1];
    // Opening the page that is already open does nothing.
    if (top && JSON.stringify(top) === JSON.stringify(route)) return;
    set({ stacks: { ...get().stacks, [get().tab]: [...stack, route] }, forward: { ...get().forward, [get().tab]: [] } });
  },
  pop() {
    const stack = get().stacks[get().tab] ?? [];
    if (!stack.length) return;
    const forward = get().forward[get().tab] ?? [];
    set({ stacks: { ...get().stacks, [get().tab]: stack.slice(0, -1) }, forward: { ...get().forward, [get().tab]: [...forward, stack[stack.length - 1]] } });
  },
  goForward() {
    const forward = get().forward[get().tab] ?? [];
    if (!forward.length) return;
    const stack = get().stacks[get().tab] ?? [];
    set({ stacks: { ...get().stacks, [get().tab]: [...stack, forward[forward.length - 1]] }, forward: { ...get().forward, [get().tab]: forward.slice(0, -1) } });
  },
  search(query) {
    set({ searchQuery: query });
    const stack = get().stacks[get().tab] ?? [];
    const top = stack[stack.length - 1];
    if (get().tab === 'search' && !stack.length) return;
    if (!(top?.name === 'tab' && top.tab === 'search')) get().push({ name: 'tab', tab: 'search' });
  },
  popToRoot() { set({ stacks: { ...get().stacks, [get().tab]: [] } }); },
  openSheet(sheet) {
    // Settings and search are pages in the desktop layout.
    if (sheet.kind === 'settings') { get().push({ name: 'settings', page: 'root' }); return; }
    if (sheet.kind === 'search') { get().search(get().searchQuery); setTimeout(() => (document.querySelector('.topbar-search input') as HTMLInputElement | null)?.focus(), 50); return; }
    set({ sheets: [...get().sheets, sheet] });
  },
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
