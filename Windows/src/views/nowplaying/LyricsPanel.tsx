import { useEffect, useMemo, useRef, useState } from 'react';
import type { Song } from '../../../shared/types';
import { usePlayer, usePlaybackTime } from '../../store/player';
import { useLibrary } from '../../store/library';
import { api } from '../../lib/bridge';
import { activeLine, parseLRC } from '../../lib/lyrics';
import { t } from '../../i18n';
import { Icon } from '../../components/Icon';

const inFlight = new Map<string, Promise<void>>();

/** Fetches lyrics once per song and saves them with it. */
export function ensureLyrics(song: Song, force = false): Promise<void> {
  if (!force && (song.lyrics || song.syncedLyrics)) return Promise.resolve();
  const key = song.id;
  const existing = inFlight.get(key);
  if (existing && !force) return existing;
  const p = api.lyrics.find({ title: song.title, artist: song.artist, album: song.album, duration: song.duration })
    .then((r) => {
      if (r && useLibrary.getState().byId.has(song.id)) {
        useLibrary.getState().updateSong(song.id, { lyrics: r.plain, syncedLyrics: r.synced, lyricsSource: r.source });
      }
    })
    .catch(() => {})
    .finally(() => { inFlight.delete(key); });
  inFlight.set(key, p);
  return p;
}

export function LyricsPanel({ song }: { song: Song }) {
  const live = useLibrary((l) => l.byId.get(song.id)) ?? song;
  const [loading, setLoading] = useState(false);
  const [tried, setTried] = useState<string | null>(null);
  const lines = useMemo(() => (live.syncedLyrics ? parseLRC(live.syncedLyrics) : []), [live.syncedLyrics]);
  const time = usePlaybackTime((s) => s.time);
  const active = lines.length ? activeLine(lines, time) : -1;
  const scroller = useRef<HTMLDivElement>(null);
  const userScroll = useRef(0);

  useEffect(() => {
    if (live.lyrics || live.syncedLyrics || tried === live.id || live.podcastEpisodeID) return;
    setTried(live.id);
    setLoading(true);
    void ensureLyrics(live).finally(() => setLoading(false));
  }, [live.id, live.lyrics, live.syncedLyrics, tried]);

  // A new song starts at the top.
  useEffect(() => { scroller.current?.scrollTo({ top: 0 }); }, [live.id]);

  useEffect(() => {
    const el = scroller.current;
    if (!el || active < 0 || Date.now() - userScroll.current < 3500) return;
    const line = el.querySelectorAll<HTMLElement>('.lyric-line')[active];
    if (line) el.scrollTo({ top: line.offsetTop - el.clientHeight * 0.3, behavior: 'smooth' });
  }, [active]);

  if (loading) return <div className="lyrics-empty"><span className="spinner" /><span>{t('lyrics_searching')}</span></div>;
  if (!lines.length && !live.lyrics) {
    return (
      <div className="lyrics-empty">
        <Icon name="quote.bubble" size={42} weight={1.6} />
        <h3>{t('lyrics_unavailable_title')}</h3>
        <p>{navigator.onLine ? t('lyrics_unavailable_description') : t('lyrics_wifi_needed_description')}</p>
        {!live.podcastEpisodeID && <button className="btn btn-small" style={{ background: 'rgba(255,255,255,0.16)', color: '#fff' }} onClick={() => { setLoading(true); void ensureLyrics(live, true).finally(() => setLoading(false)); }}>{t('lyrics_search_again')}</button>}
      </div>
    );
  }

  return (
    <div className="lyrics" ref={scroller} onWheel={() => { userScroll.current = Date.now(); }}>
      {lines.length ? (
        <div className="lyrics-lines">
          {lines.map((line, i) => {
            const distance = Math.abs(i - active);
            return (
              <button key={i} className={`lyric-line ${i === active ? 'active' : ''} ${i < active ? 'past' : ''}`}
                style={{ filter: i === active ? 'none' : `blur(${Math.min(2.2, distance * 0.55)}px)` }}
                onClick={() => { usePlayer.getState().seek(line.time); userScroll.current = 0; }}>
                {line.text || <span className="lyric-break">• • •</span>}
              </button>
            );
          })}
        </div>
      ) : (
        <div className="lyrics-plain">{live.lyrics}</div>
      )}
      <div className="lyrics-source">
        {live.lyricsSource ? `${t(lines.length ? 'lyrics_synchronized' : 'lyrics_plain')} · ${live.lyricsSource}` : t('lyrics_source_unknown')}
        {!live.podcastEpisodeID && <button className="link-btn" style={{ color: 'rgba(255,255,255,0.8)', marginLeft: 10 }} onClick={() => { setLoading(true); void ensureLyrics(live, true).finally(() => setLoading(false)); }}>{t('lyrics_search_again')}</button>}
      </div>
    </div>
  );
}

export function lyricsAvailable(song: Song | null): boolean { return !!(song?.lyrics || song?.syncedLyrics); }
