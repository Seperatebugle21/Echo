import { useSyncExternalStore } from 'react';
import en from './strings/en.json';
import { extra } from './extra';

// The same string catalog as the iOS app (12 languages), plus a few Windows-only texts.

export const languages = [
  { id: 'en', name: 'English' }, { id: 'nl', name: 'Nederlands' }, { id: 'fr', name: 'Français' }, { id: 'de', name: 'Deutsch' },
  { id: 'es', name: 'Español' }, { id: 'it', name: 'Italiano' }, { id: 'pt', name: 'Português' }, { id: 'pl', name: 'Polski' },
  { id: 'tr', name: 'Türkçe' }, { id: 'ja', name: '日本語' }, { id: 'ko', name: '한국어' }, { id: 'zh-Hans', name: '简体中文' },
] as const;

type Value = string | Record<string, string>;
type Table = Record<string, Value>;
const loaders = import.meta.glob<{ default: Table }>('./strings/*.json');
let table: Table = en as Table;
let language = 'en';
let version = 0;
const listeners = new Set<() => void>();

export function systemLanguage(): string {
  for (const l of navigator.languages ?? [navigator.language]) {
    const code = l.toLowerCase();
    if (code.startsWith('zh')) return 'zh-Hans';
    const match = languages.find((x) => code.startsWith(x.id.toLowerCase()));
    if (match) return match.id;
  }
  return 'en';
}

export async function setLanguage(id: string | undefined): Promise<void> {
  const next = id && languages.some((l) => l.id === id) ? id : systemLanguage();
  if (next !== 'en') {
    const load = loaders[`./strings/${next}.json`];
    table = load ? (await load()).default : (en as Table);
  } else table = en as Table;
  language = next;
  document.documentElement.lang = next;
  version++;
  listeners.forEach((l) => l());
}

export function currentLanguage(): string { return language; }

function lookup(key: string): Value | undefined {
  return table[key] ?? extra[language]?.[key] ?? (en as Table)[key] ?? extra.en[key];
}

/** Swift-style format strings: %@, %d, %lld, %1$@, %.1f and %%. */
export function format(template: string, args: unknown[]): string {
  let index = 0;
  return template.replace(/%(?:(\d+)\$)?(?:\.(\d+))?(@|lld|ld|lu|d|i|f|s)|%%/g, (match, position, precision, kind) => {
    if (match === '%%') return '%';
    const value = args[position ? Number(position) - 1 : index++];
    if (kind === 'f' && typeof value === 'number') return value.toFixed(precision ? Number(precision) : 1);
    if (typeof value === 'number' && kind !== '@') return Math.round(value).toLocaleString(language);
    return value == null ? '' : String(value);
  });
}

export function t(key: string, ...args: unknown[]): string {
  let value = lookup(key);
  if (value === undefined) {
    // Keys with interpolation are stored as "key %@" in the catalog.
    const withArgs = args.length ? lookup(`${key} ${args.map(() => '%@').join(' ')}`) ?? lookup(`${key} %lld`) : undefined;
    if (withArgs === undefined) return key;
    value = withArgs;
  }
  if (typeof value === 'object') {
    const n = Number(args[0] ?? 0);
    const rule = new Intl.PluralRules(language).select(n);
    value = value[rule] ?? value.other ?? Object.values(value)[0];
  }
  return args.length ? format(value, args) : value;
}

/** Re-renders the component when the language changes. */
export function useLanguage(): string {
  useSyncExternalStore((l) => { listeners.add(l); return () => listeners.delete(l); }, () => version);
  return language;
}
