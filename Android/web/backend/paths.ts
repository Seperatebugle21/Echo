// Stand-in for Windows/electron/paths.ts in the modules the Android app shares with Windows.

export const isWindows = false;

export function safeFileName(name: string, fallback = 'Echo'): string {
  let cleaned = name.replace(/[<>:"/\\|?*\u0000-\u001f]/g, ' ').replace(/\s+/g, ' ').trim();
  cleaned = cleaned.replace(/[. ]+$/g, '');
  if (!cleaned) cleaned = fallback;
  return cleaned.slice(0, 150);
}

export const dirs = {} as Record<string, string>;
export function log(...args: unknown[]): void { console.log(...args); }
