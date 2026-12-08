import { Native } from './native';

// Phone integration: system bar insets, the back button, and media controls on the
// lock screen / notification shade (navigator.mediaSession forwarded to Android).

export function installInsets(): void {
  const root = document.documentElement;
  const apply = (top: number, bottom: number, left: number, right: number, keyboard = false) => {
    root.style.setProperty('--safe-top', `${Math.max(top, 12)}px`);
    root.style.setProperty('--safe-bottom', `${bottom}px`);
    root.style.setProperty('--safe-left', `${left}px`);
    root.style.setProperty('--safe-right', `${right}px`);
    root.classList.toggle('keyboard-open', keyboard);
  };
  (window as any).__echoInsets = apply;
  apply(32, 16, 0, 0);
  void Native.insets().then((i) => { if (i.top || i.bottom) apply(i.top, i.bottom, i.left, i.right); }).catch(() => {});
}

export function installBackButton(handle: () => boolean): void {
  void Native.addListener('backButton', () => {
    if (!handle()) void Native.minimize();
  });
}

export function installMediaSession(): void {
  const handlers = new Map<string, MediaSessionActionHandler>();
  let metadata: MediaMetadata | null = null;
  let playbackState: MediaSessionPlaybackState = 'none';
  let position = { duration: 0, position: 0, playbackRate: 1 };
  let artworkSent: string | undefined;
  let timer: ReturnType<typeof setTimeout> | null = null;

  const push = () => {
    if (timer) return;
    timer = setTimeout(() => {
      timer = null;
      if (!metadata || playbackState === 'none') { artworkSent = undefined; void Native.mediaStop(); return; }
      const art = metadata.artwork?.[0]?.src;
      const artwork = art && art !== artworkSent && art.startsWith('data:') ? art : undefined;
      if (artwork) artworkSent = art;
      void Native.mediaUpdate({
        hasSong: true, playing: playbackState === 'playing',
        title: metadata.title, artist: metadata.artist, album: metadata.album,
        artwork, keepArtwork: !artwork && !!art && art === artworkSent,
        duration: position.duration, position: position.position, rate: position.playbackRate,
      });
    }, 60);
  };

  if (!('MediaMetadata' in window)) {
    (window as any).MediaMetadata = class {
      title: string; artist: string; album: string; artwork: MediaImage[];
      constructor(init: MediaMetadataInit = {}) { this.title = init.title ?? ''; this.artist = init.artist ?? ''; this.album = init.album ?? ''; this.artwork = [...(init.artwork ?? [])]; }
    };
  }

  const session = {
    get metadata() { return metadata; },
    set metadata(m: MediaMetadata | null) { metadata = m; push(); },
    get playbackState() { return playbackState; },
    set playbackState(s: MediaSessionPlaybackState) { if (s !== playbackState) { playbackState = s; push(); } },
    setActionHandler(action: MediaSessionAction, handler: MediaSessionActionHandler | null) { if (handler) handlers.set(action, handler); else handlers.delete(action); },
    setPositionState(p?: MediaPositionState) {
      position = { duration: p?.duration ?? 0, position: p?.position ?? 0, playbackRate: p?.playbackRate ?? 1 };
      push();
    },
    setCameraActive() {}, setMicrophoneActive() {},
  };
  Object.defineProperty(navigator, 'mediaSession', { value: session, configurable: true });

  void Native.addListener('mediaAction', (e) => {
    const handler = handlers.get(e.action as MediaSessionAction);
    if (handler) handler({ action: e.action as MediaSessionAction, seekTime: e.seekTime, seekOffset: e.action === 'seekforward' ? 30 : e.action === 'seekbackward' ? 15 : undefined });
  });
}
