import { net } from 'electron';

export const BROWSER_UA = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Safari/537.36';

export class HttpError extends Error {
  constructor(public status: number, message: string) { super(message); }
}

/** Chromium's network stack: honours the Windows proxy settings and certificates. */
export async function request(url: string, init: RequestInit & { timeout?: number } = {}): Promise<Response> {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), init.timeout ?? 25000);
  try {
    const headers = new Headers(init.headers);
    if (!headers.has('User-Agent')) headers.set('User-Agent', BROWSER_UA);
    const response = await net.fetch(url, { ...init, headers, signal: init.signal ?? controller.signal });
    return response;
  } finally {
    clearTimeout(timer);
  }
}

export async function getJSON<T = any>(url: string, init: RequestInit & { timeout?: number } = {}): Promise<T> {
  const response = await request(url, init);
  if (!response.ok) throw new HttpError(response.status, `HTTP ${response.status} for ${new URL(url).host}`);
  return (await response.json()) as T;
}

export async function getText(url: string, init: RequestInit & { timeout?: number } = {}): Promise<string> {
  const response = await request(url, init);
  if (!response.ok) throw new HttpError(response.status, `HTTP ${response.status} for ${new URL(url).host}`);
  return response.text();
}

export async function getBuffer(url: string, init: RequestInit & { timeout?: number } = {}): Promise<Buffer> {
  const response = await request(url, init);
  if (!response.ok) throw new HttpError(response.status, `HTTP ${response.status} for ${new URL(url).host}`);
  return Buffer.from(await response.arrayBuffer());
}
