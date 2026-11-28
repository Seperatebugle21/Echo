// Puts the latest official yt-dlp.exe in resources/bin, so the installer ships with it.
// Echo copies it to %APPDATA%\Echo\bin on first start, where it can update itself.
import fs from 'node:fs';
import path from 'node:path';

const target = path.resolve('resources/bin/yt-dlp.exe');
fs.mkdirSync(path.dirname(target), { recursive: true });
const url = 'https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp.exe';
const response = await fetch(url, { redirect: 'follow' });
if (!response.ok) throw new Error(`Download failed: HTTP ${response.status}`);
const data = Buffer.from(await response.arrayBuffer());
if (data.length < 5_000_000) throw new Error('yt-dlp.exe looks incomplete');
fs.writeFileSync(target, data);
console.log(`yt-dlp.exe saved (${(data.length / 1e6).toFixed(1)} MB)`);
