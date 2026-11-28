import { create } from 'zustand';
import { api } from '../lib/bridge';

export type AppTab = 'home' | 'library' | 'podcasts' | 'fetch' | 'search' | 'settings' | 'playlists' | 'favorites' | 'songs';
export const allTabs: AppTab[] = ['home', 'library', 'podcasts', 'fetch', 'search', 'settings', 'playlists', 'favorites', 'songs'];

export type HomeSection =
  | 'nowPlaying' | 'quickAccess' | 'quickPicks' | 'forYou' | 'recentlyPlayed' | 'artists' | 'recentlyAdded'
  | 'discovery' | 'albums' | 'favorites' | 'podcasts' | 'onlineAlbums'
  | 'hiddenGems' | 'revisitAlbums' | 'listeningWeek' | 'vibe' | 'surprise' | 'flow' | 'timeMachine' | 'upNext'
  | 'playlists' | 'favoriteAlbums';
export const allHomeSections: HomeSection[] = ['nowPlaying', 'quickAccess', 'quickPicks', 'forYou', 'recentlyPlayed', 'artists', 'recentlyAdded',
  'discovery', 'albums', 'favorites', 'podcasts', 'onlineAlbums', 'hiddenGems', 'revisitAlbums', 'listeningWeek', 'vibe', 'surprise', 'flow',
  'timeMachine', 'upNext', 'playlists', 'favoriteAlbums'];
export const defaultHomeSections: HomeSection[] = allHomeSections.slice(0, 20);

export interface Palette { gradient: boolean; first: string; second: string; direction: 'horizontal' | 'vertical' | 'diagonal'; whiteText: boolean }
export type EqPreset = 'flat' | 'bassBoost' | 'bassReducer' | 'trebleBoost' | 'vocal' | 'acoustic' | 'pop' | 'rock' | 'electronic' | 'custom';
export const eqFrequencies = [60, 150, 400, 1000, 2400, 15000];
export const eqPresets: Record<Exclude<EqPreset, 'custom'>, number[]> = {
  flat: [0, 0, 0, 0, 0, 0], bassBoost: [6, 4, 2, 0, 0, 0], bassReducer: [-6, -4, -2, 0, 0, 0], trebleBoost: [0, 0, 0, 1, 4, 6],
  vocal: [-3, -2, 1, 4, 3, -1], acoustic: [3, 2, 1, 2, 3, 3], pop: [-1, 2, 4, 3, 1, -1], rock: [4, 3, -2, -1, 3, 4], electronic: [5, 3, 0, -2, 2, 4],
};

export interface Settings {
  onboarded: boolean;
  language?: string;
  appearance: 'system' | 'light' | 'dark' | 'custom';
  darkStyle: 'charcoal' | 'black';
  palette: Palette;
  separatePalettes: boolean;
  lightPalette: Palette;
  darkPalette: Palette;
  accent: string;
  accentFromArtwork: boolean;
  backgroundFromArtwork: boolean;
  fullCover: boolean;
  showCovers: boolean;
  liquidGlass: 'refraction' | 'frosted';
  reduceMotion: boolean;
  homeSections: HomeSection[];
  tabs: AppTab[];
  startTab: AppTab;
  normalization: boolean;
  transition: 'direct' | 'gapless' | 'crossfade';
  crossfadeSeconds: number;
  mono: boolean;
  volume: number;
  outputDevice: string;
  eqEnabled: boolean;
  eqPreset: EqPreset;
  eqGains: number[];
  intelligenceEnabled: boolean;
  aiProvider: 'openai' | 'gemini' | 'custom';
  aiKey: string;
  aiModel: string;
  aiBaseURL: string;
  musixmatchApiKey: string;
  geniusAccessToken: string;
  musicFolder: string;
  copyImports: boolean;
  podcastCountry: string;
  autoplay: boolean;
  closeToMini: boolean;
  /** Set once the desktop design has been applied to older settings. */
  desktopDesign?: boolean;
}

export const defaultPalette: Palette = { gradient: false, first: '182235', second: '64478C', direction: 'diagonal', whiteText: true };

export const defaultSettings: Settings = {
  onboarded: false,
  appearance: 'dark',
  darkStyle: 'charcoal',
  palette: defaultPalette,
  separatePalettes: false,
  lightPalette: defaultPalette,
  darkPalette: defaultPalette,
  accent: '8B5CF6',
  accentFromArtwork: false,
  backgroundFromArtwork: false,
  fullCover: false,
  showCovers: true,
  liquidGlass: 'refraction',
  reduceMotion: false,
  homeSections: defaultHomeSections,
  tabs: ['home', 'library', 'podcasts', 'fetch', 'search'],
  startTab: 'home',
  normalization: true,
  transition: 'gapless',
  crossfadeSeconds: 6,
  mono: false,
  volume: 1,
  outputDevice: '',
  eqEnabled: false,
  eqPreset: 'flat',
  eqGains: [0, 0, 0, 0, 0, 0],
  intelligenceEnabled: false,
  aiProvider: 'openai',
  aiKey: '',
  aiModel: 'gpt-4.1-mini',
  aiBaseURL: '',
  musixmatchApiKey: '',
  geniusAccessToken: '',
  musicFolder: '',
  copyImports: true,
  podcastCountry: 'be',
  autoplay: true,
  closeToMini: false,
  desktopDesign: true,
};

interface SettingsState extends Settings {
  loaded: boolean;
  load(): Promise<void>;
  set(patch: Partial<Settings>): void;
}

let timer: number | undefined;

export const useSettings = create<SettingsState>((set, get) => ({
  ...defaultSettings,
  loaded: false,
  async load() {
    const saved = await api.store.load<Partial<Settings>>('settings');
    const next = { ...defaultSettings, ...(saved ?? {}), loaded: true };
    // The desktop design uses violet; the old default red moves along once.
    if (saved && !saved.desktopDesign) {
      if (!saved.accent || saved.accent === 'FF3B30') next.accent = '8B5CF6';
      next.desktopDesign = true;
      set(next);
      get().set({});
      return;
    }
    set(next);
  },
  set(patch) {
    set(patch);
    window.clearTimeout(timer);
    timer = window.setTimeout(() => {
      const { loaded, load, set: _s, ...values } = get();
      void api.store.save('settings', values);
    }, 200);
  },
}));

export const tabSymbol: Record<AppTab, string> = {
  home: 'house.fill', podcasts: 'dot.radiowaves', library: 'square.stack.fill', fetch: 'arrow.down.circle', search: 'magnifyingglass',
  settings: 'gearshape.fill', playlists: 'music.note.list', favorites: 'heart.fill', songs: 'music.note',
};
export const tabTitle: Record<AppTab, string> = {
  home: 'contentview_home', podcasts: 'podcasts_title', library: 'contentview_library', fetch: 'contentview_fetch', search: 'contentview_search',
  settings: 'contentview_settings', playlists: 'contentview_playlists', favorites: 'contentview_favorites', songs: 'contentview_songs',
};

export const accentPresets: { id: string; hex: string }[] = [
  { id: 'violet', hex: '8B5CF6' },
  { id: 'red', hex: 'FF3B30' }, { id: 'orange', hex: 'FF9500' }, { id: 'gold', hex: 'E5AC16' }, { id: 'green', hex: '248A3D' }, { id: 'mint', hex: '00A88F' },
  { id: 'teal', hex: '008B9E' }, { id: 'blue', hex: '007AFF' }, { id: 'indigo', hex: '5856D6' }, { id: 'purple', hex: 'AF52DE' }, { id: 'pink', hex: 'E83E80' },
];
