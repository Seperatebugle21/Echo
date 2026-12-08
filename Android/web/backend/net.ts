import { Native, fromBase64 } from '../native';

// Network requests go through Android's own HTTP stack: no CORS, and Echo can set
// the User-Agent and cookies the same way the Windows app does.

export const BROWSER_UA = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Safari/537.36';

export class HttpError extends Error {
  constructor(public status: number, message: string) { super(message); }
}

export async function request(url: string, init: RequestInit & { timeout?: number } = {}): Promise<Response> {
  const headers: Record<string, string> = {};
  new Headers(init.headers).forEach((v, k) => { headers[k] = v; });
  if (!Object.keys(headers).some((k) => k.toLowerCase() === 'user-agent')) headers['User-Agent'] = BROWSER_UA;
  const body = typeof init.body === 'string' ? init.body : init.body == null ? undefined : String(init.body);
  const r = await Native.http({ url, method: (init.method ?? 'GET').toUpperCase(), headers, body, timeout: init.timeout ?? 25000 });
  const out = new Headers();
  for (const [k, v] of Object.entries(r.headers ?? {})) { try { out.set(k, v); } catch { /* skip invalid header */ } }
  const nullBody = [101, 204, 205, 304].includes(r.status);
  const response = new Response(nullBody ? null : fromBase64(r.data), { status: r.status < 200 || r.status > 599 ? 500 : r.status, headers: out });
  Object.defineProperty(response, 'url', { value: r.url || url });
  return response;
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

export async function getBuffer(url: string, init: RequestInit & { timeout?: number } = {}): Promise<Uint8Array> {
  const response = await request(url, init);
  if (!response.ok) throw new HttpError(response.status, `HTTP ${response.status} for ${new URL(url).host}`);
  return new Uint8Array(await response.arrayBuffer());
}
