import { useEffect, useState, useSyncExternalStore } from 'react';
import type { Song } from '../../shared/types';
import { useSettings, type Palette } from '../store/settings';
import { usePlayer } from '../store/player';
import { useLibrary, recentlyPlayed } from '../store/library';
import { api, artURL } from './bridge';
import { hexToRgb, luminance, paletteFrom, type ArtPalette } from './colors';

const media = window.matchMedia('(prefers-color-scheme: dark)');
export function useSystemDark(): boolean {
  return useSyncExternalStore((cb) => { media.addEventListener('change', cb); return () => media.removeEventListener('change', cb); }, () => media.matches);
}

export function useArtPalette(song: Song | null | undefined): ArtPalette | null {
  const [palette, setPalette] = useState<ArtPalette | null>(null);
  const url = song?.artwork ? artURL(song.id, song.artwork, 'small') : undefined;
  useEffect(() => {
    let alive = true;
    if (!url) { setPalette(null); return; }
    void paletteFrom(url).then((p) => { if (alive) setPalette(p); });
    return () => { alive = false; };
  }, [url]);
  return palette;
}

export function paletteBackground(p: Palette): string {
  if (!p.gradient) return '#' + p.first;
  const dir = p.direction === 'horizontal' ? '90deg' : p.direction === 'vertical' ? '180deg' : '135deg';
  return `linear-gradient(${dir}, #${p.first}, #${p.second})`;
}

/** The scheme (dark/light text) the interface uses right now. */
export function useScheme(): 'dark' | 'light' {
  const s = useSettings();
  const systemDark = useSystemDark();
  if (s.appearance === 'dark') return 'dark';
  if (s.appearance === 'light') return 'light';
  if (s.appearance === 'custom') {
    const p = s.separatePalettes ? (systemDark ? s.darkPalette : s.lightPalette) : s.palette;
    return p.whiteText ? 'dark' : 'light';
  }
  return systemDark ? 'dark' : 'light';
}

export function useApplyTheme(): { background: string } {
  const s = useSettings();
  const systemDark = useSystemDark();
  const scheme = useScheme();
  const current = usePlayer((p) => p.queue[p.index] ?? null);
  const fallback = useLibrary((l) => (current ? null : recentlyPlayed(l)[0] ?? null));
  const art = useArtPalette(s.accentFromArtwork || s.backgroundFromArtwork ? current ?? fallback : null);

  let background = scheme === 'dark' ? (s.darkStyle === 'black' ? '#000000' : '#1c1f24') : '#f2f2f7';
  if (s.appearance === 'custom') background = paletteBackground(s.separatePalettes ? (systemDark ? s.darkPalette : s.lightPalette) : s.palette);
  if (s.backgroundFromArtwork && art) {
    const [a, b] = scheme === 'dark' ? art.darkBackground : art.lightBackground;
    background = `linear-gradient(135deg, ${a}, ${b})`;
  }
  const accent = s.accentFromArtwork && art ? (scheme === 'dark' ? art.accentDark : art.accentLight) : '#' + s.accent;

  useEffect(() => {
    const root = document.documentElement;
    root.dataset.scheme = scheme;
    root.dataset.dark = s.darkStyle;
    root.style.setProperty('--accent', accent);
    const rgb = hexToRgb(accent);
    root.style.setProperty('--accent-rgb', rgb.join(', '));
    root.style.setProperty('--on-accent', luminance(rgb) > 0.5 ? '#000' : '#fff');
    root.style.setProperty('--bg', background);
    root.classList.toggle('reduce-motion', s.reduceMotion);
    void api.app.titleBar(scheme === 'dark' ? '#ffffff' : '#000000');
  }, [scheme, accent, background, s.darkStyle, s.reduceMotion]);

  return { background };
}
