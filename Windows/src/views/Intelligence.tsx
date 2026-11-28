import { useEffect, useRef, useState } from 'react';
import { t, useLanguage } from '../i18n';
import { useSettings } from '../store/settings';
import { musicSongs, useLibrary, playlistSongs } from '../store/library';
import { usePlayer } from '../store/player';
import { useUI } from '../store/ui';
import { api } from '../lib/bridge';
import { fuzzyFilter } from '../lib/search';
import { Icon } from '../components/Icon';
import { Spinner } from '../components/controls';

// Echo Intelligence: chat with an AI model that can search your library and
// control playback through a small set of registered Echo actions.

interface Message { role: 'system' | 'user' | 'assistant' | 'tool'; content: string; tool_calls?: any[]; tool_call_id?: string }

const tools = [
  { type: 'function', function: { name: 'search_library', description: 'Search songs in the local Echo library by title, artist, album or genre.', parameters: { type: 'object', properties: { query: { type: 'string' }, limit: { type: 'number' } }, required: ['query'] } } },
  { type: 'function', function: { name: 'play_songs', description: 'Play songs from the library by their ids, in order.', parameters: { type: 'object', properties: { ids: { type: 'array', items: { type: 'string' } }, shuffle: { type: 'boolean' } }, required: ['ids'] } } },
  { type: 'function', function: { name: 'queue_songs', description: 'Add songs to the queue, either next or at the end.', parameters: { type: 'object', properties: { ids: { type: 'array', items: { type: 'string' } }, next: { type: 'boolean' } }, required: ['ids'] } } },
  { type: 'function', function: { name: 'control_playback', description: 'Control playback.', parameters: { type: 'object', properties: { action: { type: 'string', enum: ['play', 'pause', 'next', 'previous', 'shuffle_on', 'shuffle_off', 'repeat_off', 'repeat_all', 'repeat_one'] } }, required: ['action'] } } },
  { type: 'function', function: { name: 'playback_status', description: 'What is playing now and what is up next.', parameters: { type: 'object', properties: {} } } },
  { type: 'function', function: { name: 'list_playlists', description: 'List playlists with their ids and song counts.', parameters: { type: 'object', properties: {} } } },
  { type: 'function', function: { name: 'play_playlist', description: 'Play a playlist by id.', parameters: { type: 'object', properties: { id: { type: 'string' }, shuffle: { type: 'boolean' } }, required: ['id'] } } },
  { type: 'function', function: { name: 'create_playlist', description: 'Create a playlist with the given songs.', parameters: { type: 'object', properties: { name: { type: 'string' }, ids: { type: 'array', items: { type: 'string' } } }, required: ['name', 'ids'] } } },
  { type: 'function', function: { name: 'open_screen', description: 'Open a tab in Echo.', parameters: { type: 'object', properties: { tab: { type: 'string', enum: ['home', 'library', 'podcasts', 'fetch', 'search', 'settings'] } }, required: ['tab'] } } },
];

function run(name: string, args: any): unknown {
  const lib = useLibrary.getState();
  const p = usePlayer.getState();
  const byIds = (ids: string[]) => (ids ?? []).map((id) => lib.byId.get(id)).filter(Boolean) as ReturnType<typeof musicSongs>;
  switch (name) {
    case 'search_library': return fuzzyFilter(musicSongs(lib), String(args.query ?? ''), (s) => [s.title, s.artist, s.album ?? '', s.genre ?? ''], Math.min(50, args.limit ?? 20)).map((s) => ({ id: s.id, title: s.title, artist: s.artist, album: s.album, genre: s.genre, year: s.year, plays: s.playCount ?? 0 }));
    case 'play_songs': { const songs = byIds(args.ids); if (!songs.length) return { error: 'not found' }; p.playSongs(songs, 0, { shuffle: !!args.shuffle }); return { playing: songs.length }; }
    case 'queue_songs': { const songs = byIds(args.ids); if (args.next) p.playNext(songs); else p.addToQueue(songs); return { queued: songs.length }; }
    case 'control_playback': {
      const a = args.action;
      if (a === 'play' && !p.playing) p.toggle(); else if (a === 'pause' && p.playing) p.toggle();
      else if (a === 'next') p.next(); else if (a === 'previous') p.previous();
      else if (a === 'shuffle_on' && !p.shuffle) p.toggleShuffle(); else if (a === 'shuffle_off' && p.shuffle) p.toggleShuffle();
      else if (a?.startsWith('repeat_')) usePlayer.setState({ repeat: a.slice(7) as any });
      return { ok: true };
    }
    case 'playback_status': { const cur = p.current(); return { playing: p.playing, current: cur && { title: cur.title, artist: cur.artist }, upNext: p.queue.slice(p.index + 1, p.index + 6).map((s) => `${s.title} – ${s.artist}`) }; }
    case 'list_playlists': return lib.playlists.map((x) => ({ id: x.id, name: x.name, songs: playlistSongs(lib, x).length, smart: !!x.smart }));
    case 'play_playlist': { const pl = lib.playlists.find((x) => x.id === args.id); if (!pl) return { error: 'not found' }; p.playSongs(playlistSongs(lib, pl), 0, { shuffle: !!args.shuffle }); return { ok: true }; }
    case 'create_playlist': { const pl = lib.createPlaylist({ name: String(args.name), songIds: byIds(args.ids).map((s) => s.id) }); return { id: pl.id }; }
    case 'open_screen': useUI.getState().closeAllSheets(); useUI.getState().setTab(args.tab); return { ok: true };
  }
  return { error: 'unknown tool' };
}

export function Intelligence() {
  useLanguage();
  const s = useSettings();
  const [messages, setMessages] = useState<Message[]>([]);
  const [input, setInput] = useState('');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const list = useRef<HTMLDivElement>(null);
  useEffect(() => { list.current?.scrollTo({ top: list.current.scrollHeight, behavior: 'smooth' }); }, [messages, busy]);
  const base = s.aiProvider === 'gemini' ? 'https://generativelanguage.googleapis.com/v1beta/openai' : s.aiProvider === 'openai' ? 'https://api.openai.com/v1' : s.aiBaseURL;
  const send = async () => {
    const text = input.trim();
    if (!text || busy) return;
    if (!s.aiKey && s.aiProvider !== 'custom') { setError(t('ai_error_credentials')); return; }
    setInput(''); setError(null);
    const system: Message = { role: 'system', content: `You are Echo Intelligence inside the Echo music app for Windows. Be brief and friendly. Answer in the user's language. Use tools to search the library before playing. Library: ${musicSongs(useLibrary.getState()).length} songs.` };
    let convo: Message[] = [...messages, { role: 'user', content: text }];
    setMessages(convo);
    setBusy(true);
    try {
      for (let step = 0; step < 6; step++) {
        const response = await api.ai.chat(base, s.aiKey, { model: s.aiModel, messages: [system, ...convo], tools, tool_choice: 'auto' });
        const message = response?.choices?.[0]?.message;
        if (!message) throw new Error(t('ai_error_response'));
        convo = [...convo, { role: 'assistant', content: message.content ?? '', tool_calls: message.tool_calls }];
        setMessages(convo);
        if (!message.tool_calls?.length) break;
        for (const call of message.tool_calls) {
          let args: any = {};
          try { args = JSON.parse(call.function.arguments || '{}'); } catch { /* invalid arguments */ }
          const result = run(call.function.name, args);
          convo = [...convo, { role: 'tool', tool_call_id: call.id, content: JSON.stringify(result) }];
        }
        setMessages(convo);
      }
    } catch (e) { setError((e as Error).message); }
    finally { setBusy(false); }
  };
  const visible = messages.filter((m) => (m.role === 'user' || m.role === 'assistant') && m.content);
  return (
    <div className="ai">
      <div className="ai-orb" aria-hidden><span /><span /><span /></div>
      <div className="ai-head"><span className="title2">{t('ai_title')}</span><span className="secondary subhead">{t('ai_subtitle')}</span></div>
      <div className="ai-messages" ref={list}>
        {!visible.length && !busy && <div className="ai-ready">{t('ai_ready')}</div>}
        {visible.map((m, i) => <div key={i} className={`ai-msg ${m.role}`}>{m.content}</div>)}
        {busy && <div className="ai-msg assistant"><Spinner size={16} /> <span className="secondary">{t('ai_thinking')}</span></div>}
        {error && <div className="ai-error">{error}</div>}
      </div>
      <div className="ai-input">
        <input className="field" placeholder={t('ai_prompt')} value={input} onChange={(e) => setInput(e.target.value)} onKeyDown={(e) => { if (e.key === 'Enter') void send(); }} autoFocus />
        <button className="icon-btn" style={{ background: 'var(--accent)', color: 'var(--on-accent)' }} aria-label={t('ai_send')} onClick={() => void send()} disabled={busy}><Icon name="paperplane.fill" size={18} /></button>
        <button className="icon-btn" aria-label={t('ai_new')} title={t('ai_new')} onClick={() => { setMessages([]); setError(null); }}><Icon name="square.and.pencil" size={18} /></button>
      </div>
    </div>
  );
}
