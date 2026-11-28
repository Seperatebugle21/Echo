import { useEffect, useLayoutEffect, useRef, useState, type ReactNode } from 'react';
import { create } from 'zustand';
import { Icon } from './Icon';
import { Glass } from './glass/Glass';
import { t } from '../i18n';

export function Toggle({ on, onChange, label, disabled }: { on: boolean; onChange: (v: boolean) => void; label?: string; disabled?: boolean }) {
  return <button role="switch" aria-checked={on} aria-label={label} disabled={disabled} className={`toggle ${on ? 'on' : ''}`} onClick={() => onChange(!on)} style={{ opacity: disabled ? 0.4 : 1 }} />;
}

export function Segmented<T extends string | number | boolean>({ value, options, onChange, style }: { value: T; options: { value: T; label: ReactNode }[]; onChange: (v: T) => void; style?: React.CSSProperties }) {
  const ref = useRef<HTMLDivElement>(null);
  const [thumb, setThumb] = useState({ left: 2, width: 0 });
  const index = Math.max(0, options.findIndex((o) => o.value === value));
  useLayoutEffect(() => {
    const el = ref.current?.children[index + 1] as HTMLElement | undefined;
    if (el) setThumb({ left: el.offsetLeft, width: el.offsetWidth });
  }, [index, options.length]);
  useEffect(() => {
    const ro = new ResizeObserver(() => { const el = ref.current?.children[index + 1] as HTMLElement | undefined; if (el) setThumb({ left: el.offsetLeft, width: el.offsetWidth }); });
    if (ref.current) ro.observe(ref.current);
    return () => ro.disconnect();
  }, [index]);
  return (
    <div className="segmented" ref={ref} role="tablist" style={style}>
      <span className="seg-thumb" style={{ left: thumb.left, width: thumb.width }} />
      {options.map((o) => (
        <button key={String(o.value)} role="tab" aria-selected={o.value === value} className={o.value === value ? 'on' : ''} onClick={() => onChange(o.value)}>{o.label}</button>
      ))}
    </div>
  );
}

export function Slider({ value, min = 0, max = 1, step, onChange, onCommit, label, style, fillColor }: { value: number; min?: number; max?: number; step?: number; onChange: (v: number) => void; onCommit?: (v: number) => void; label?: string; style?: React.CSSProperties; fillColor?: string }) {
  const ref = useRef<HTMLDivElement>(null);
  const [active, setActive] = useState(false);
  const fraction = (Math.min(max, Math.max(min, value)) - min) / (max - min || 1);
  const at = (clientX: number) => {
    const b = ref.current!.getBoundingClientRect();
    let v = min + Math.min(1, Math.max(0, (clientX - b.left) / b.width)) * (max - min);
    if (step) v = Math.round(v / step) * step;
    return v;
  };
  return (
    <div ref={ref} className={`slider ${active ? 'active' : ''}`} style={style} role="slider" aria-label={label} aria-valuemin={min} aria-valuemax={max} aria-valuenow={value} tabIndex={0}
      onKeyDown={(e) => {
        const d = step ?? (max - min) / 20;
        if (e.key === 'ArrowRight' || e.key === 'ArrowUp') { const v = Math.min(max, value + d); onChange(v); onCommit?.(v); e.preventDefault(); }
        if (e.key === 'ArrowLeft' || e.key === 'ArrowDown') { const v = Math.max(min, value - d); onChange(v); onCommit?.(v); e.preventDefault(); }
      }}
      onPointerDown={(e) => { (e.target as HTMLElement).setPointerCapture(e.pointerId); setActive(true); onChange(at(e.clientX)); }}
      onPointerMove={(e) => { if (active) onChange(at(e.clientX)); }}
      onPointerUp={(e) => { setActive(false); onCommit?.(at(e.clientX)); }}
      onPointerCancel={() => setActive(false)}>
      <div className="slider-track"><div className="slider-fill" style={{ width: `${fraction * 100}%`, background: fillColor }} /></div>
    </div>
  );
}

export function SearchField({ value, onChange, placeholder, autoFocus, onSubmit, style }: { value: string; onChange: (v: string) => void; placeholder: string; autoFocus?: boolean; onSubmit?: () => void; style?: React.CSSProperties }) {
  return (
    <div className="search-field" style={style}>
      <Icon name="magnifyingglass" size={17} />
      <input className="field" value={value} placeholder={placeholder} autoFocus={autoFocus} spellCheck={false}
        onChange={(e) => onChange(e.target.value)} onKeyDown={(e) => { if (e.key === 'Enter') onSubmit?.(); if (e.key === 'Escape' && value) { onChange(''); e.stopPropagation(); } }} />
      {value && <button className="clear" aria-label={t('action_close')} onClick={() => onChange('')}><Icon name="xmark.circle.fill" size={18} /></button>}
    </div>
  );
}

export function Group({ title, footer, children, plainTitle }: { title?: ReactNode; footer?: ReactNode; children: ReactNode; plainTitle?: boolean }) {
  return (
    <div className="group-wrap">
      {title && <div className={`group-title ${plainTitle ? 'plain' : ''}`}>{title}</div>}
      <div className="group">{children}</div>
      {footer && <div className="group-footer">{footer}</div>}
    </div>
  );
}

export function Cell({ icon, color, title, subtitle, value, chevron, onClick, children, destructive, inset }: { icon?: string; color?: string; title: ReactNode; subtitle?: ReactNode; value?: ReactNode; chevron?: boolean; onClick?: () => void; children?: ReactNode; destructive?: boolean; inset?: number }) {
  const content = (
    <>
      {icon && <span className="cell-icon" style={{ color: color ?? 'var(--accent)', background: `color-mix(in srgb, ${color ?? 'var(--accent)'} 14%, transparent)` }}><Icon name={icon} size={17} weight={2.3} /></span>}
      <span className="grow col" style={{ gap: 2, padding: '4px 0' }}>
        <span>{title}</span>
        {subtitle && <span className="caption secondary" style={{ lineHeight: 1.35 }}>{subtitle}</span>}
      </span>
      {value != null && <span className="cell-value">{value}</span>}
      {children}
      {chevron && <Icon name="chevron.right" size={16} className="chev" weight={2.6} />}
    </>
  );
  const style = { ['--inset' as any]: `${inset ?? (icon ? 62 : 16)}px` };
  return onClick
    ? <button className={`cell ${destructive ? 'destructive' : ''}`} onClick={onClick} style={style}>{content}</button>
    : <div className={`cell ${destructive ? 'destructive' : ''}`} style={style}>{content}</div>;
}

// MARK: Context menus

export interface MenuItem { label: string; icon?: string; action?: () => void; destructive?: boolean; separator?: boolean; disabled?: boolean; checked?: boolean }
interface MenuState { items: MenuItem[] | null; x: number; y: number; header?: ReactNode; open(x: number, y: number, items: MenuItem[], header?: ReactNode): void; close(): void }
export const useMenu = create<MenuState>((set) => ({ items: null, x: 0, y: 0, open: (x, y, items, header) => set({ items, x, y, header }), close: () => set({ items: null }) }));

export function openMenu(e: React.MouseEvent | MouseEvent | { clientX: number; clientY: number }, items: MenuItem[], header?: ReactNode) {
  if ('preventDefault' in e) { e.preventDefault(); (e as any).stopPropagation?.(); }
  useMenu.getState().open(e.clientX, e.clientY, items, header);
}

export function MenuLayer() {
  const { items, x, y, close, header } = useMenu();
  const ref = useRef<HTMLDivElement>(null);
  const [pos, setPos] = useState({ left: x, top: y, origin: 'top left' });
  useLayoutEffect(() => {
    if (!items || !ref.current) return;
    const b = ref.current.getBoundingClientRect();
    const left = x + b.width > window.innerWidth - 8 ? Math.max(8, x - b.width) : x;
    const top = y + b.height > window.innerHeight - 8 ? Math.max(8, y - b.height) : y;
    setPos({ left, top, origin: `${left < x ? 'right' : 'left'} ${top < y ? 'bottom' : 'top'}` });
  }, [items, x, y]);
  useEffect(() => {
    if (!items) return;
    const key = (e: KeyboardEvent) => { if (e.key === 'Escape') close(); };
    window.addEventListener('keydown', key);
    window.addEventListener('blur', close);
    return () => { window.removeEventListener('keydown', key); window.removeEventListener('blur', close); };
  }, [items, close]);
  if (!items) return null;
  return (
    <div style={{ position: 'fixed', inset: 0, zIndex: 94 }} onPointerDown={close} onContextMenu={(e) => { e.preventDefault(); close(); }}>
      <Glass ref={ref as any} radius={22} className="menu glass-strong" style={{ left: pos.left, top: pos.top, ['--origin' as any]: pos.origin }} onPointerDown={(e) => e.stopPropagation()}>
        <div className="col">
          {header && <div className="menu-header">{header}</div>}
          {items.map((item, i) => item.separator
            ? <div key={i} className="menu-sep" />
            : (
              <button key={i} className={`menu-item ${item.destructive ? 'destructive' : ''}`} disabled={item.disabled} style={{ opacity: item.disabled ? 0.4 : 1 }}
                onClick={() => { close(); item.action?.(); }}>
                {item.checked != null && <span style={{ width: 16 }}>{item.checked && <Icon name="checkmark" size={15} weight={3} />}</span>}
                <span className="grow truncate">{item.label}</span>
                {item.icon && <Icon name={item.icon} size={18} className="menu-icon" />}
              </button>
            ))}
        </div>
      </Glass>
    </div>
  );
}

export function Spinner({ size = 20 }: { size?: number }) {
  return <div className="spinner" style={{ width: size, height: size }} />;
}

export function ProgressRing({ value, size = 28, stroke = 3, color = 'var(--accent)' }: { value: number; size?: number; stroke?: number; color?: string }) {
  const r = (size - stroke) / 2, c = 2 * Math.PI * r;
  return (
    <svg width={size} height={size} className="progress-ring">
      <circle cx={size / 2} cy={size / 2} r={r} fill="none" stroke="var(--fill)" strokeWidth={stroke} />
      <circle cx={size / 2} cy={size / 2} r={r} fill="none" stroke={color} strokeWidth={stroke} strokeDasharray={c} strokeDashoffset={c * (1 - Math.max(0, Math.min(1, value)))} strokeLinecap="round" style={{ transition: 'stroke-dashoffset 0.3s' }} />
    </svg>
  );
}

export function Empty({ icon, title, text, children }: { icon: string; title: string; text?: string; children?: ReactNode }) {
  return (
    <div className="empty">
      <Icon name={icon} size={46} weight={1.6} />
      <h3>{title}</h3>
      {text && <p>{text}</p>}
      {children}
    </div>
  );
}
