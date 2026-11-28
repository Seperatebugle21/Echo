// Starts Echo with a fresh profile, imports the given music folder and takes
// screenshots of the main screens. Usage: node scripts/screens.mjs <music dir> <out dir>
import { createRequire } from 'node:module';
const { _electron: electron } = createRequire(import.meta.url)('playwright');
import fs from 'node:fs';
import path from 'node:path';
import os from 'node:os';

const [musicDir, outDir = 'screens'] = process.argv.slice(2);
fs.mkdirSync(outDir, { recursive: true });
const profile = fs.mkdtempSync(path.join(os.tmpdir(), 'echo-profile-'));
fs.mkdirSync(path.join(profile, 'data'), { recursive: true });
fs.writeFileSync(path.join(profile, 'data', 'settings.json'), JSON.stringify({ onboarded: true, language: process.env.ECHO_LANG || 'nl', musicFolder: path.join(profile, 'Music'), ...(process.env.ECHO_SETTINGS ? JSON.parse(process.env.ECHO_SETTINGS) : {}) }));
fs.writeFileSync(path.join(profile, 'data', 'window.json'), JSON.stringify({ width: Number(process.env.W || 1280), height: Number(process.env.H || 820) }));

const app = await electron.launch({ executablePath: path.resolve('node_modules/electron/dist/electron'), args: ['.', '--no-sandbox'], env: { ...process.env, ECHO_USER_DATA: profile } });
const page = await app.firstWindow();
const errors = [];
page.on('pageerror', (e) => errors.push(String(e)));
page.on('console', (m) => { if (m.type() === 'error') errors.push(m.text()); });
await page.waitForSelector('.tabbar', { timeout: 20000 });
const shot = async (name) => { await page.waitForTimeout(900); await page.screenshot({ path: path.join(outDir, name + '.png') }); console.log('shot', name); };

if (musicDir) {
  const files = fs.readdirSync(musicDir).map((f) => path.join(musicDir, f));
  const result = await page.evaluate(async (files) => window.echo.invoke('library:import', files, []).then(async (r) => {
    // Some listening history so Home has something to show.
    const now = Date.now();
    r.added.forEach((s, i) => { s.syncedLyrics = ['Hold on to the night', 'City lights are fading slow', 'We were never meant to stay', 'Running through the afterglow', 'Every echo calls your name', 'Turn it up and let it go', 'Hold on to the night', 'Till the morning comes around'].map((l, j) => `[00:${String(j * 4 + 1).padStart(2, '0')}.00]${l}`).join('\n'); s.lyricsSource = 'LRCLIB'; if (i % 2 === 0) { s.playCount = 10 - (i % 7); s.lastPlayed = now - i * 3600e3; const d = new Date(now - (i % 6) * 86400e3); s.dailyPlays = { [`${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`]: 3 + (i % 4) }; } });
    await window.echo.invoke('store:save', 'library', { version: 1, songs: r.added });
    await window.echo.invoke('store:save', 'favorites', { songs: [r.added[0].id, r.added[3].id, r.added[7].id], albums: [] });
    await window.echo.invoke('store:save', 'playlists', [{ id: 'p1', name: 'Road Trip', songIds: r.added.slice(0, 8).map((s) => s.id), cover: { kind: 'builtin', name: 'illustration-05.jpg' }, createdAt: now, updatedAt: now }, { id: 'p2', name: 'Focus', songIds: r.added.slice(5, 12).map((s) => s.id), createdAt: now, updatedAt: now }]);
    await window.echo.invoke('store:flush');
    return r.added.length;
  }), files);
  console.log('imported', result);
  await page.reload();
  await page.waitForSelector('.tabbar');
}

const steps = (process.env.STEPS || 'home,nowplaying,lyrics,queue,library,album,artist,playlist,fetch,podcasts,settings,customization,eq').split(',');
for (const step of steps) {
  try {
    switch (step) {
      case 'home': await page.click('.tab-item >> nth=0'); await shot('01-home'); break;
      case 'nowplaying':
        await page.locator('.tile').first().click();
        await page.waitForTimeout(800);
        await shot('02-home-playing');
        await page.click('[data-mini-player] .mini-track');
        await page.waitForTimeout(900);
        await shot('03-now-playing');
        break;
      case 'lyrics': await page.click('.np-action[aria-pressed] >> nth=0'); await shot('04-lyrics'); break;
      case 'queue': await page.click('.np-action[aria-pressed] >> nth=1'); await shot('05-queue'); await page.keyboard.press('Escape'); await page.waitForTimeout(600); break;
      case 'library': await page.click('.tab-item >> nth=1'); await shot('06-library'); break;
      case 'album': await page.click('.collection-card >> nth=1'); await page.waitForTimeout(500); await page.click('.grid-tile >> nth=0'); await shot('07-album'); await page.keyboard.press('Alt+ArrowLeft'); await page.keyboard.press('Alt+ArrowLeft'); break;
      case 'artist': await page.click('.collection-card >> nth=0'); await page.waitForTimeout(500); await shot('08-artists'); await page.click('.grid-tile >> nth=0'); await shot('09-artist'); await page.keyboard.press('Alt+ArrowLeft'); await page.keyboard.press('Alt+ArrowLeft'); break;
      case 'playlist': await page.click('.feature-card >> nth=1'); await page.waitForTimeout(500); await page.click('.grid-tile >> nth=0'); await shot('10-playlist'); await page.keyboard.press('Alt+ArrowLeft'); await page.keyboard.press('Alt+ArrowLeft'); break;
      case 'fetch': await page.click('.tab-item >> nth=3'); await shot('11-fetch'); break;
      case 'podcasts': await page.click('.tab-item >> nth=2'); await shot('12-podcasts'); break;
      case 'settings': await page.click('.tab-item >> nth=0'); await page.click('[aria-label="Instellingen"], [aria-label="Settings"]'); await shot('13-settings'); break;
      case 'customization': await page.click('.sheet .cell >> nth=2'); await shot('14-customization'); await page.click('.sheet .nav-bar-row .glass >> nth=0'); await page.waitForTimeout(400); break;
      case 'eq': await page.click('.sheet .cell >> nth=1'); await page.waitForTimeout(300); await shot('15-equalizer'); await page.keyboard.press('Escape'); break;
    }
  } catch (e) { console.log('step failed', step, e.message.split('\n')[0]); await shot('fail-' + step); }
}
console.log('errors:', JSON.stringify(errors.slice(0, 20), null, 1));
await app.close();
