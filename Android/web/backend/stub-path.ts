// Just enough of node:path for the shared modules.
export function extname(p: string): string { const m = p.match(/(\.[^./\\]*)$/); return m ? m[1] : ''; }
export function basename(p: string, ext?: string): string { const b = p.split(/[\\/]/).pop() ?? ''; return ext && b.endsWith(ext) ? b.slice(0, -ext.length) : b; }
export function dirname(p: string): string { const i = Math.max(p.lastIndexOf('/'), p.lastIndexOf('\\')); return i > 0 ? p.slice(0, i) : '/'; }
export function join(...parts: string[]): string { return parts.join('/').replace(/\/+/g, '/'); }
export function resolve(p: string): string { return p; }
export default { extname, basename, dirname, join, resolve };
