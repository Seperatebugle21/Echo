import { api, isAndroid } from './bridge';

// Echo Online: the same Supabase project and database as the iOS app
// (Documentation/EchoOnline.sql), over its REST API.

export const ONLINE_URL = 'https://fpscwopknbphsrgcybsy.supabase.co';
export const ONLINE_KEY = 'sb_publishable_6JLzAE2muPSh4tudaY8yqQ_m1KrSkUn';
export const AUTH_CALLBACK = 'echo://auth-callback';

/** A song as it travels between Echos: title, artist, album, seconds, YouTube id. */
export interface Track { t: string; a: string; l?: string; d?: number; y?: string }

export interface Session { access: string; refresh: string; expiresAt: number; userId: string; contact: string }
export interface Profile { id: string; username: string; display_name: string; bio: string; avatar_color: number; pinned: Track[]; share_activity?: boolean }
export interface Friend {
  id: string; username: string; display_name: string; bio: string; avatar_color: number; pinned: Track[];
  last_seen?: string; track?: Track | null; playing: boolean; activity_at?: string;
}
export interface FriendRequest { id: string; username: string; display_name: string; avatar_color: number; incoming: boolean }
export interface UserResult { id: string; username: string; display_name: string; avatar_color: number; status: 'none' | 'sent' | 'received' | 'friend' | string }
export interface LeaderboardEntry { id: string; username: string; display_name: string; avatar_color: number; listens: number; seconds: number; top_artist?: string; me: boolean }
export interface Stats {
  listens: number; seconds: number;
  artists: { a: string; n: number }[]; songs: { t: string; a: string; l?: string; y?: string; n: number }[];
  genres: { g: string; n: number }[]; days: { d: string; n: number }[]; recent: { t: string; a: string; l?: string; y?: string; at?: string }[];
}
export interface Discovery { title: string; artist: string; album?: string; yt?: string; friends: string[]; plays: number }
export interface Member { id: string; username: string; display_name?: string; avatar_color: number; host?: boolean }
export interface SharedPlaylist {
  id: string; owner: string; owner_name: string; name: string; description: string; invite_code: string;
  updated_at?: string; tracks: number; members: Member[];
}
export interface SharedTrack { id: string; playlist_id: string; position: number; title: string; artist: string; album?: string; seconds?: number; yt?: string; added_by?: string }
export interface LiveRoom { id: string; name: string; code: string; host: string; host_name: string; avatar_color: number; track?: Track | null; playing: boolean; listeners: number }
export interface RoomState {
  id: string; host: string; name: string; code: string; track?: Track | null; playing: boolean; position: number;
  queue: (Track & { by?: string })[]; active: boolean; updated_at: string; now: string; members: Member[];
  messages: { id: number; body: string; at?: string; user_id: string; name: string; avatar_color: number }[];
}
export interface InboxItem {
  id: number; sender: string; sender_name: string; avatar_color: number; kind: 'song' | 'album' | 'playlist' | 'artist' | string;
  title: string; subtitle?: string; tracks: Track[]; message?: string; seen: boolean; created_at?: string;
}

export const memberName = (m: { display_name?: string; username: string }) => (m.display_name || m.username);
export const isListening = (f: Friend) => f.playing && Date.parse(f.activity_at ?? '') > Date.now() - 600_000;
export const isOnline = (f: Friend) => Date.parse(f.last_seen ?? '') > Date.now() - 180_000;
export const artworkFor = (track?: Track | null) => (track?.y ? `https://i.ytimg.com/vi/${track.y}/hqdefault.jpg` : undefined);
export const palette = ['#FF4566', '#FF9500', '#FACC14', '#33C759', '#30B0C7', '#0A84FF', '#5E5CE6', '#BF5AF2'];
export const colorFor = (i: number) => palette[((i % palette.length) + palette.length) % palette.length];

export class OnlineError extends Error {}

const SESSION_KEY = 'online-session';
let session: Session | null = null;
let loaded = false;
let refreshing: Promise<void> | null = null;
/** Server clock minus this device's clock, so rooms stay in sync. */
export let clockOffset = 0;

export async function loadSession(): Promise<Session | null> {
  if (!loaded) {
    session = await api.store.load<Session>(SESSION_KEY).catch(() => null);
    loaded = true;
  }
  return session;
}
export const currentSession = () => session;

function saveSession(next: Session | null) {
  session = next;
  void api.store.save(SESSION_KEY, next).catch(() => {});
}

function claims(token: string): Record<string, any> | null {
  try {
    const part = token.split('.')[1].replace(/-/g, '+').replace(/_/g, '/');
    return JSON.parse(decodeURIComponent(escape(atob(part + '='.repeat((4 - (part.length % 4)) % 4)))));
  } catch { return null; }
}

function contact(email?: string, phone?: string) { return email || (phone ? '+' + phone.replace(/\D/g, '') : ''); }

function sessionFrom(json: any): Session {
  if (!json?.access_token || !json?.refresh_token) throw new OnlineError(errorText('online_error_signed_out'));
  const user = json.user ?? claims(json.access_token) ?? {};
  const id = user.id ?? user.sub;
  if (!id) throw new OnlineError(errorText('online_error_signed_out'));
  return { access: json.access_token, refresh: json.refresh_token, expiresAt: Date.now() + ((Number(json.expires_in) || 3600) - 30) * 1000, userId: id, contact: contact(user.email, user.phone) };
}

// The translation function is passed in so this file stays free of React.
let errorText: (key: string) => string = (k) => k;
export function setTranslator(fn: (key: string) => string) { errorText = fn; }

async function raw(path: string, init: { method?: string; body?: unknown; token?: string | null; prefer?: string }) {
  const headers: Record<string, string> = { apikey: ONLINE_KEY, 'Content-Type': 'application/json' };
  if (init.token) headers.Authorization = `Bearer ${init.token}`;
  if (init.prefer) headers.Prefer = init.prefer;
  let response: Response;
  try {
    response = await fetch(ONLINE_URL + path, { method: init.method ?? 'GET', headers, body: init.body === undefined ? undefined : JSON.stringify(init.body) });
  } catch {
    throw new OnlineError(errorText('online_error_server'));
  }
  const date = response.headers.get('Date');
  if (date) { const server = Date.parse(date); if (!Number.isNaN(server)) clockOffset = server - Date.now(); }
  return response;
}

function message(text: string, status: number): string {
  let json: any = null;
  try { json = JSON.parse(text); } catch { /* not JSON */ }
  const value = String(json?.msg ?? json?.message ?? json?.error_description ?? json?.error ?? text ?? '').toLowerCase();
  if (value.includes('invalid login') || value.includes('invalid_credentials') || value.includes('invalid_grant')) return errorText('online_error_login');
  if (value.includes('already registered') || value.includes('already exists') || value.includes('user_already_exists')) return errorText('online_error_email_used');
  if (value.includes('does not exist') || value.includes('could not find') || status === 404) return errorText('online_error_schema');
  return json?.msg ?? json?.message ?? json?.error_description ?? (status ? `${errorText('online_error_server')} (${status})` : errorText('online_error_server'));
}

async function refreshSession(): Promise<void> {
  if (refreshing) return refreshing;
  const current = session;
  if (!current) throw new OnlineError(errorText('online_error_signed_out'));
  refreshing = (async () => {
    const response = await raw('/auth/v1/token?grant_type=refresh_token', { method: 'POST', body: { refresh_token: current.refresh } });
    const text = await response.text();
    if (!response.ok) throw new OnlineError(message(text, response.status));
    saveSession(sessionFrom(JSON.parse(text)));
  })().finally(() => { refreshing = null; });
  return refreshing;
}

/** Called when the account is gone or signed out elsewhere. */
let onSignedOut: () => void = () => {};
export function setSignedOutHandler(fn: () => void) { onSignedOut = fn; }

export async function request<T = unknown>(path: string, init: { method?: string; body?: unknown; prefer?: string; signedIn?: boolean } = {}): Promise<T> {
  const signedIn = init.signedIn !== false;
  if (signedIn) {
    if (!session) throw new OnlineError(errorText('online_error_signed_out'));
    if (session.expiresAt < Date.now()) await refreshSession().catch(() => {});
  }
  let response = await raw(path, { ...init, token: signedIn ? session?.access : null });
  if (response.status === 401 && signedIn) {
    try { await refreshSession(); } catch { saveSession(null); onSignedOut(); throw new OnlineError(errorText('online_error_signed_out')); }
    response = await raw(path, { ...init, token: session?.access });
  }
  const text = await response.text();
  if (!response.ok) throw new OnlineError(message(text, response.status));
  return (text ? JSON.parse(text) : null) as T;
}

export const rest = <T = unknown>(path: string, init: { method?: string; body?: unknown; prefer?: string } = {}) => request<T>('/rest/v1/' + path, init);
export const rpc = <T = unknown>(name: string, params: Record<string, unknown> = {}, signedIn = true) =>
  request<T>('/rest/v1/rpc/' + name, { method: 'POST', body: params, signedIn });

// MARK: Accounts

export async function signUp(email: string, password: string, username: string): Promise<boolean> {
  const name = username.trim().toLowerCase();
  const free = await rpc<boolean>('echo_username_available', { name }, false);
  if (!free) throw new OnlineError(errorText('online_username_taken'));
  const json = await request<any>(`/auth/v1/signup?redirect_to=${encodeURIComponent(AUTH_CALLBACK)}`, { method: 'POST', signedIn: false, body: { email: email.trim(), password, data: { username: name, display_name: username.trim() } } });
  // With "Confirm email" on, Supabase sends a mail first and returns no session.
  if (!json?.access_token) return false;
  saveSession(sessionFrom(json));
  return true;
}

export async function signIn(email: string, password: string): Promise<void> {
  saveSession(sessionFrom(await request('/auth/v1/token?grant_type=password', { method: 'POST', signedIn: false, body: { email: email.trim(), password } })));
}

export function phoneNumber(text: string): string {
  const digits = text.replace(/\D/g, '');
  if (!text.trim().startsWith('+') && digits.startsWith('00')) return '+' + digits.slice(2);
  return '+' + digits;
}

export async function sendCode(phone: string): Promise<void> {
  await request('/auth/v1/otp', { method: 'POST', signedIn: false, body: { phone: phoneNumber(phone) } });
}

export async function verifyCode(phone: string, code: string): Promise<void> {
  saveSession(sessionFrom(await request('/auth/v1/verify', { method: 'POST', signedIn: false, body: { phone: phoneNumber(phone), token: code.replace(/\D/g, ''), type: 'sms' } })));
}

export function authorizeURL(provider: 'google' | 'apple'): string {
  return `${ONLINE_URL}/auth/v1/authorize?provider=${provider}&redirect_to=${encodeURIComponent(AUTH_CALLBACK)}`;
}

/** Finishes a Google or Apple sign-in from the address the browser came back to. */
export function finishSignIn(callback: string): void {
  const values = new Map<string, string>();
  const at = callback.search(/[?#]/);
  for (const part of (at >= 0 ? callback.slice(at + 1) : '').split(/[&#?]/)) {
    const [k, v] = part.split('=');
    if (k && v !== undefined) values.set(k, decodeURIComponent(v.replace(/\+/g, ' ')));
  }
  const problem = values.get('error_description') ?? values.get('error');
  if (problem) throw new OnlineError(problem);
  saveSession(sessionFrom({ access_token: values.get('access_token'), refresh_token: values.get('refresh_token'), expires_in: values.get('expires_in') }));
}

/** Opens Google or Apple sign-in: on Android in the browser (the answer comes back as a link), on Windows in a window. */
export async function startProviderSignIn(provider: 'google' | 'apple'): Promise<string | null> {
  const url = authorizeURL(provider);
  if (isAndroid) { await api.app.openExternal(url); return null; }
  return api.online.oauth(url, AUTH_CALLBACK);
}

export function signOutLocally() {
  const token = session?.access;
  saveSession(null);
  if (token) void raw('/auth/v1/logout', { method: 'POST', token }).catch(() => {});
}

export const generatedUsername = (name?: string) => !!name && /^user[0-9a-f]{8,16}$/.test(name);
