import { WebPlugin } from '@capacitor/core';

// A stand-in for the Java plugin in a desktop browser (design previews with `vite`):
// documents live in localStorage, everything that needs the phone answers with nothing.

export class EchoPreview extends WebPlugin {
  async storeLoadAll() {
    const entries: Record<string, string> = {};
    for (let i = 0; i < localStorage.length; i++) {
      const k = localStorage.key(i)!;
      if (k.startsWith('echo-store:')) entries[k.slice(11)] = localStorage.getItem(k)!;
    }
    return { entries };
  }
  async storeSave({ key, value }: { key: string; value: string }) { localStorage.setItem('echo-store:' + key, value); }
  async http({ url, method, headers, body }: { url: string; method?: string; headers?: Record<string, string>; body?: string }) {
    const r = await fetch(url, { method, headers, body });
    const bytes = new Uint8Array(await r.arrayBuffer());
    let s = '';
    for (let i = 0; i < bytes.length; i += 0x8000) s += String.fromCharCode(...bytes.subarray(i, i + 0x8000));
    const h: Record<string, string> = {};
    r.headers.forEach((v, k) => { h[k] = v; });
    return { status: r.status, url: r.url, headers: h, data: btoa(s) };
  }
  async exists({ paths }: { paths: string[] }) { return { result: paths.map(() => false) }; }
  async builtinCovers() { return { names: Array.from({ length: 48 }, (_, i) => `graphic-${String(i + 1).padStart(2, '0')}.jpg`) }; }
  async info() { return { version: '1.0.0', dataPath: '/data', musicFolder: '/storage/emulated/0/Android/data/com.echomusic.android/files/Music/Echo', podcastFolder: '/podcasts', locale: navigator.language, android: '15', device: 'Browser preview' }; }
  async insets() { return { top: 36, bottom: 20, left: 0, right: 0 }; }
  async readLog() { return { text: '' }; }
  async ytdlpStatus() { return { version: '2026.11.30' }; }
  async pickAudio() { return { uris: [] }; }
  async pickImage() { return {}; }
  async backupPick() { return {}; }
  async backupCreate() { return {}; }
}

const quiet = ['storeSave', 'appendLog', 'mediaUpdate', 'mediaStop', 'systemBars', 'notify', 'deleteFiles', 'removeArtwork', 'minimize', 'clearCache', 'openExternal', 'ytdlpCancel', 'copyArtwork'];
for (const name of quiet) if (!(name in EchoPreview.prototype)) (EchoPreview.prototype as any)[name] = async () => ({});
