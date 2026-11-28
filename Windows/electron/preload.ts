import { contextBridge, ipcRenderer, webUtils } from 'electron';

// The interface's only door to the system: a small, explicit API.

async function call<T>(channel: string, ...args: unknown[]): Promise<T> {
  const result = await ipcRenderer.invoke(channel, ...args);
  if (!result?.ok) throw new Error(result?.error ?? 'Unknown error');
  return result.value as T;
}

function on(channel: string, fn: (...args: any[]) => void): () => void {
  const listener = (_e: unknown, ...args: any[]) => fn(...args);
  ipcRenderer.on(channel, listener);
  return () => { ipcRenderer.removeListener(channel, listener); };
}

const api = {
  platform: process.platform,
  invoke: call,
  on,
  pathForFile: (file: File) => webUtils.getPathForFile(file),
};

contextBridge.exposeInMainWorld('echo', api);
export type EchoBridge = typeof api;
