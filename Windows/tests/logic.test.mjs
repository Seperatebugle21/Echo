import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { createRequire } from 'node:module';
import { bundle } from './build-test-bundle.mjs';

const require = createRequire(import.meta.url);
const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'echo-test-'));
const load = async (entry) => { const out = path.join(tmp, path.basename(entry) + '.cjs'); await bundle(entry, out); return require(out); };
const fixture = (name) => JSON.parse(fs.readFileSync(path.resolve('../Tests/Fixtures', name), 'utf8'));

test('YouTube Music: album page', async () => {
  const ytm = await load('electron/ytmusic.ts');
  const root = fixture('youtube-album.json');
  const page = ytm.trackPage(root, ytm.artists(ytm.header(root)), 'Album');
  assert.equal(page.recognized, true);
  assert.ok(page.tracks.length > 0, 'tracks parsed');
  for (const t of page.tracks) { assert.match(t.id, /^[\w-]{11}$/); assert.ok(t.title); }
});

test('YouTube Music: playlist and continuation', async () => {
  const ytm = await load('electron/ytmusic.ts');
  const page = ytm.trackPage(fixture('youtube-playlist.json'));
  assert.equal(page.recognized, true);
  assert.ok(page.tracks.length > 0);
  const next = ytm.trackPage(fixture('youtube-playlist-next.json'));
  assert.equal(next.recognized, true);
});

test('YouTube Music: artist search and song', async () => {
  const ytm = await load('electron/ytmusic.ts');
  const results = ytm.searchResults(fixture('youtube-artist-search.json'));
  assert.ok(results.artists.length > 0, 'artists found');
  assert.match(results.artists[0].id, /^UC/);
  const albums = ytm.albumsIn(fixture('youtube-artist-albums.json'), results.artists[0]);
  assert.ok(albums.every((a) => a.id.startsWith('MPRE')));
  assert.equal(ytm.parseDuration('3:45'), 225000);
  assert.equal(ytm.parseDuration('1:02:03'), 3723000);
  assert.equal(ytm.parseDuration('3:75'), 0);
});

test('Spotify link parsing', async () => {
  const sp = await load('electron/spotify.ts');
  assert.deepEqual(sp.parseSpotifyURL('https://open.spotify.com/intl-nl/playlist/37i9dQZF1DXcBWIGoYBM5M?si=1'), { type: 'playlist', id: '37i9dQZF1DXcBWIGoYBM5M' });
  assert.deepEqual(sp.parseSpotifyURL('spotify:track:4uLU6hMCjMI75M1A2tKUQC'), { type: 'track', id: '4uLU6hMCjMI75M1A2tKUQC' });
  assert.equal(sp.parseSpotifyURL('https://example.com/playlist/1'), null);
});

test('Smart playlists: presets, ranges and sorting', async () => {
  const smart = await load('src/lib/smart.ts');
  const now = Date.now();
  const songs = [
    { id: 'a', title: 'A', artist: 'X', file: '', duration: 1, dateAdded: now, year: 1985, playCount: 5, genre: 'Rock' },
    { id: 'b', title: 'B', artist: 'Y', file: '', duration: 1, dateAdded: now - 90 * 864e5, year: 1999, playCount: 0, genre: 'Pop' },
    { id: 'c', title: 'C', artist: 'X', file: '', duration: 1, dateAdded: now, year: 1989, playCount: 9, lastPlayed: now - 200 * 864e5 },
  ];
  const eighties = smart.evaluate(smart.presetDefinition('eighties'), songs, new Set());
  assert.deepEqual(eighties.map((s) => s.id), ['a', 'c']);
  const most = smart.evaluate(smart.presetDefinition('mostPlayed'), songs, new Set());
  assert.deepEqual(most.map((s) => s.id), ['c', 'a']);
  const forgotten = smart.evaluate(smart.presetDefinition('forgotten'), songs, new Set());
  assert.ok(forgotten.some((s) => s.id === 'c') && forgotten.some((s) => s.id === 'b'));
  const fav = smart.evaluate(smart.presetDefinition('favorites'), songs, new Set(['b']));
  assert.deepEqual(fav.map((s) => s.id), ['b']);
  const genre = smart.evaluate({ rules: [smart.rule({ field: 'genre', comparison: 'equals', text: 'rock' })], matchAll: true, sort: 'title', limit: null }, songs, new Set());
  assert.deepEqual(genre.map((s) => s.id), ['a']);
});

test('LRC lyrics', async () => {
  const lrc = await load('src/lib/lyrics.ts');
  const lines = lrc.parseLRC('[ar:Someone]\n[00:01.50]First\n[00:03.00][00:10.00]Twice\n[00:05.2]Third');
  assert.deepEqual(lines.map((l) => l.text), ['First', 'Twice', 'Third', 'Twice']);
  assert.equal(lines[2].time, 5.2);
  assert.equal(lrc.activeLine(lines, 4), 1);
  assert.equal(lrc.activeLine(lines, 0.5), -1);
});

test('Loudness: a full-scale 1 kHz sine measures about -3 LUFS', async () => {
  const l = await load('src/audio/loudness.ts');
  const rate = 48000, n = rate * 5;
  const ch = new Float32Array(n);
  for (let i = 0; i < n; i++) ch[i] = Math.sin((2 * Math.PI * 1000 * i) / rate);
  const r = l.measure([ch, ch], rate);
  // BS.1770: a 0 dBFS 1 kHz sine in both channels is -0.0 LUFS per channel sum ≈ +0 – the reference for one channel is -3.01.
  assert.ok(Math.abs(r.lufs - 0) < 0.6, `got ${r.lufs}`);
  const mono = l.measure([ch], rate);
  assert.ok(Math.abs(mono.lufs - -3.01) < 0.6, `mono got ${mono.lufs}`);
  assert.ok(Math.abs(r.peak) < 0.1);
  assert.equal(l.normalizationGain(-8, -0.2), -6);
  assert.equal(l.normalizationGain(-20, -3), 2);
});

test('Search: accents, order and small typos', async () => {
  const s = await load('src/lib/search.ts');
  const items = [{ t: 'Café del Mar', a: 'Energy 52' }, { t: 'Midnight Drive', a: 'Nova Lane' }, { t: 'Drive My Car', a: 'The Beatles' }];
  const f = (q) => s.fuzzyFilter(items, q, (x) => [x.t, x.a]).map((x) => x.t);
  assert.deepEqual(f('cafe'), ['Café del Mar']);
  assert.deepEqual(f('drive nova'), ['Midnight Drive']);
  assert.ok(f('beatels').includes('Drive My Car'));
});

test('File names are safe on Windows', async () => {
  const p = await load('electron/paths.ts');
  assert.equal(p.safeFileName('AC/DC: Back in Black?'), 'AC DC Back in Black');
  assert.equal(p.safeFileName('con'), '_con');
  assert.equal(p.safeFileName('name...'), 'name');
});

test('Podcasts: RSS feed with enclosures, durations and transcripts', async () => {
  const http = await import('node:http');
  const rss = `<?xml version="1.0"?><rss xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd" xmlns:podcast="https://podcastindex.org/namespace/1.0" xmlns:content="http://purl.org/rss/1.0/modules/content/"><channel>
    <title>Echo Talks</title><itunes:author>Echo &amp; Friends</itunes:author><description><![CDATA[<p>About <b>music</b></p>]]></description>
    <itunes:image href="https://example.com/show.jpg"/>
    <item><title>Episode 2</title><guid>ep2</guid><pubDate>Tue, 10 Nov 2026 10:00:00 GMT</pubDate><itunes:duration>01:02:03</itunes:duration>
      <enclosure url="https://example.com/ep2.mp3" type="audio/mpeg" length="1"/><podcast:transcript url="https://example.com/ep2.vtt" type="text/vtt"/></item>
    <item><title>Episode 1</title><guid>ep1</guid><pubDate>Mon, 02 Nov 2026 10:00:00 GMT</pubDate><itunes:duration>754</itunes:duration>
      <enclosure url="https://example.com/ep1.mp3" type="audio/mpeg" length="1"/></item>
    <item><title>Video only</title><enclosure url="https://example.com/v.mp4" type="video/mp4"/></item>
  </channel></rss>`;
  const server = http.createServer((_q, r) => { r.setHeader('Content-Type', 'application/rss+xml'); r.end(rss); });
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  const port = server.address().port;
  try {
    const pod = await load('electron/podcasts.ts');
    const feed = await pod.feed({ id: '42', title: 'x', author: '', feedUrl: `http://127.0.0.1:${port}/feed` });
    assert.equal(feed.show.title, 'Echo Talks');
    assert.equal(feed.show.author, 'Echo & Friends');
    assert.equal(feed.show.description, 'About music');
    assert.deepEqual(feed.episodes.map((e) => e.title), ['Episode 2', 'Episode 1']);
    assert.equal(feed.episodes[0].duration, 3723);
    assert.equal(feed.episodes[1].duration, 754);
    assert.equal(feed.episodes[0].transcriptUrl, 'https://example.com/ep2.vtt');
    assert.equal(feed.episodes[0].id, '42:ep2');
  } finally { server.close(); }
});

test('Lyrics: Musixmatch user token, renewal and Genius without a token', async () => {
  process.env.ECHO_TEST_USER_DATA = fs.mkdtempSync(path.join(tmp, 'userdata-'));
  // Not load(): src/lib/lyrics.ts has the same file name and is already cached.
  const out = path.join(tmp, 'electron-lyrics.cjs');
  await bundle('electron/lyrics.ts', out);
  const lyrics = require(out);
  const token = 'a1'.repeat(27), renewed = 'b'.repeat(54);
  assert.equal(lyrics.extractMusixmatchToken(`  ${token} `), token);
  assert.equal(lyrics.extractMusixmatchToken(`---- Debug Info ----\n[UserToken]: ${token}\n[Device]: iPhone`), token);
  assert.equal(lyrics.extractMusixmatchToken('not a token'), null);
  assert.equal(lyrics.musixmatchLRC('[{"text":"One","time":{"total":1.5}},{"text":"Two","time":{"total":62.25}}]'), '[00:01.50]One\n[01:02.25]Two');

  const dataDir = path.join(process.env.ECHO_TEST_USER_DATA, 'data');
  fs.mkdirSync(dataDir, { recursive: true });
  fs.writeFileSync(path.join(dataDir, 'settings.json'), JSON.stringify({ musixmatchUserToken: token, musixmatchTokenGenerated: true }));
  const macro = { message: { header: { status_code: 200 }, body: { macro_calls: {
    'matcher.track.get': { message: { header: { status_code: 200 }, body: { track: { track_name: 'Paper Lantern', artist_name: 'Example', track_length: 180, instrumental: 0 } } } },
    'track.lyrics.get': { message: { header: { status_code: 404 }, body: '' } },
    'track.subtitles.get': { message: { header: { status_code: 200 }, body: { subtitle_list: [{ subtitle: { subtitle_body: '[{"text":"One","time":{"total":1.5}}]' } }] } } },
  } } } };
  const seen = [];
  const realFetch = globalThis.fetch;
  globalThis.fetch = async (url) => {
    const u = new URL(String(url));
    seen.push(u.host + u.pathname);
    const json = (v) => new Response(JSON.stringify(v), { status: 200, headers: { 'Content-Type': 'application/json' } });
    if (u.host === 'lrclib.net') return new Response('[]', { status: u.pathname.endsWith('/get') ? 404 : 200 });
    if (u.pathname === '/ws/1.1/token.get') return json({ message: { header: { status_code: 200 }, body: { user_token: renewed } } });
    if (u.pathname === '/ws/1.1/macro.subtitles.get') {
      return u.searchParams.get('usertoken') === renewed ? json(macro) : json({ message: { header: { status_code: 401 }, body: '' } });
    }
    return new Response('', { status: 404 });
  };
  try {
    const result = await lyrics.find({ title: 'Paper Lantern', artist: 'Example', duration: 180 });
    assert.equal(result?.source, 'Musixmatch');
    assert.equal(result?.synced, '[00:01.50]One');
    assert.ok(seen.includes('apic.musixmatch.com/ws/1.1/token.get'), 'expired generated token renewed');

    // Genius without a token: public search, then the song page.
    fs.writeFileSync(path.join(dataDir, 'settings.json'), JSON.stringify({}));
    globalThis.fetch = async (url, init) => {
      const u = new URL(String(url));
      assert.equal(new Headers(init?.headers).get('Authorization'), null);
      if (u.host === 'lrclib.net') return new Response('[]', { status: u.pathname.endsWith('/get') ? 404 : 200 });
      if (u.host === 'genius.com' && u.pathname === '/api/search/song') {
        return new Response(JSON.stringify({ response: { sections: [{ hits: [{ type: 'song', result: { url: 'https://genius.com/example-lyrics' } }] }] } }), { status: 200 });
      }
      if (u.href === 'https://genius.com/example-lyrics') return new Response('<div data-lyrics-container="true">Line one<br>Line two</div><div></div>', { status: 200 });
      return new Response('', { status: 404 });
    };
    const genius = await lyrics.find({ title: 'Paper Lantern', artist: 'Example', duration: 180 });
    assert.equal(genius?.source, 'Genius');
    assert.equal(genius?.plain, 'Line one\nLine two');
  } finally {
    globalThis.fetch = realFetch;
  }
});
