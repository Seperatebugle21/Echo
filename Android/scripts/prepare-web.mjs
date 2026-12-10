// Copies the shared assets of Echo for Windows (app icon, 48 playlist covers) and the app icons into public/.
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = path.dirname(path.dirname(fileURLToPath(import.meta.url)));
const windows = path.join(root, '..', 'Windows');
const pub = path.join(root, 'public');
fs.rmSync(pub, { recursive: true, force: true });
fs.mkdirSync(path.join(pub, 'covers'), { recursive: true });
fs.copyFileSync(path.join(windows, 'public', 'icon.png'), path.join(pub, 'icon.png'));
const covers = fs.readdirSync(path.join(windows, 'resources', 'covers')).filter((n) => n.endsWith('.jpg'));
for (const name of covers) fs.copyFileSync(path.join(windows, 'resources', 'covers', name), path.join(pub, 'covers', name));
// The launcher icons for Settings → App customization (made by Scripts/make-app-icons.py).
fs.cpSync(path.join(root, 'web', 'app-icons'), path.join(pub, 'app-icons'), { recursive: true });
console.log(`public/: icon, ${covers.length} covers and the app icons`);
