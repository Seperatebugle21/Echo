// Converts the iOS string catalog into one JSON file per language, so the
// Windows app shows exactly the same texts in the same 12 languages.
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const here = path.dirname(fileURLToPath(import.meta.url));
const source = path.resolve(here, '../../Echo.swiftpm/Echo/Localizable.xcstrings');
const out = path.resolve(here, '../src/i18n/strings');
const catalog = JSON.parse(fs.readFileSync(source, 'utf8'));
const languages = ['en', 'nl', 'fr', 'de', 'es', 'it', 'pt', 'pl', 'tr', 'ja', 'ko', 'zh-Hans'];
const result = Object.fromEntries(languages.map((l) => [l, {}]));

function unit(entry) {
  if (!entry) return undefined;
  if (entry.stringUnit) return entry.stringUnit.value;
  const plural = entry.variations?.plural;
  if (plural) {
    const forms = {};
    for (const [form, value] of Object.entries(plural)) forms[form] = value.stringUnit?.value;
    return forms;
  }
  const device = entry.variations?.device;
  if (device) return unit(device.mac ?? device.other ?? Object.values(device)[0]);
  return undefined;
}

for (const [key, value] of Object.entries(catalog.strings)) {
  const locs = value.localizations ?? {};
  for (const lang of languages) {
    const v = unit(locs[lang]);
    if (v !== undefined) result[lang][key] = v;
  }
}
fs.mkdirSync(out, { recursive: true });
for (const lang of languages) {
  fs.writeFileSync(path.join(out, `${lang}.json`), JSON.stringify(result[lang]));
  console.log(lang, Object.keys(result[lang]).length);
}
