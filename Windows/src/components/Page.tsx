import { useEffect, useRef, useState, type ReactNode } from 'react';
import { Glass } from './glass/Glass';
import { Icon } from './Icon';
import { useUI } from '../store/ui';
import { t } from '../i18n';

/** A glass circle button, the iOS 26 toolbar style. */
export function GlassIconButton({ icon, label, onClick, size = 44, iconSize = 19, active, disabled, style, fill }: { icon: string; label: string; onClick?: (e: React.MouseEvent) => void; size?: number; iconSize?: number; active?: boolean; disabled?: boolean; style?: React.CSSProperties; fill?: boolean }) {
  return (
    <Glass as="button" radius="capsule" interactive aria-label={label} title={label} disabled={disabled} onClick={onClick as any}
      style={{ width: size, height: size, display: 'inline-flex', alignItems: 'center', justifyContent: 'center', flexShrink: 0, color: active ? 'var(--accent)' : 'var(--text)', opacity: disabled ? 0.4 : 1, ...style }}>
      <Icon name={icon} size={iconSize} weight={2.3} fill={fill} />
    </Glass>
  );
}

interface PageProps {
  title?: string;
  /** Show the large title in the content (iOS large-title navigation). */
  large?: boolean;
  back?: boolean;
  onBack?: () => void;
  trailing?: ReactNode;
  children: ReactNode;
  /** Content drawn behind the navigation bar (hero artwork). */
  hero?: boolean;
  compactTitle?: string;
  scrollKey?: string;
  onScroll?: (y: number) => void;
  bottomPadding?: number;
  titleAccessory?: ReactNode;
}

export function Page({ title, large = true, back, onBack, trailing, children, hero, compactTitle, onScroll, titleAccessory }: PageProps) {
  const ref = useRef<HTMLDivElement>(null);
  const threshold = hero ? 260 : large ? 44 : 4;
  // Only whether the title bar is compact is kept in state: the page is drawn again when
  // that flips, not on every frame of scrolling.
  const [compact, setCompact] = useState(false);
  const pop = useUI((s) => s.pop);
  useEffect(() => {
    const el = ref.current;
    if (!el) return;
    let frame = 0;
    const handler = () => {
      cancelAnimationFrame(frame);
      frame = requestAnimationFrame(() => { setCompact(el.scrollTop > threshold); onScroll?.(el.scrollTop); });
    };
    setCompact(el.scrollTop > threshold);
    el.addEventListener('scroll', handler, { passive: true });
    return () => { el.removeEventListener('scroll', handler); cancelAnimationFrame(frame); };
  }, [onScroll, threshold]);
  return (
    <div className="tab-page">
      <div className="scroll" ref={ref}>
        <div className="page" style={hero ? { paddingTop: 0, maxWidth: 'none' } : undefined}>
          {large && title && !hero && (
            <div className="row page-pad" style={{ minHeight: 52, marginTop: back ? 52 : 4, marginBottom: 8, gap: 12 }}>
              <h1 className="large-title grow truncate" style={{ opacity: compact ? 0 : 1, transition: 'opacity 0.2s' }}>{title}</h1>
              {titleAccessory}
              {!back && trailing && <div className="row gap8">{trailing}</div>}
            </div>
          )}
          {!large && !hero && <div style={{ height: 56 }} />}
          {children}
        </div>
      </div>
      <div className={`nav-bar ${compact ? 'compact' : ''} ${back || !large || hero || compact ? 'visible' : ''}`}>
        <div className="nav-bar-blur" />
        <div className="nav-bar-row">
          {back ? <GlassIconButton icon="chevron.left" label={t('action_back')} onClick={() => (onBack ?? pop)()} iconSize={21} /> : <span style={{ width: 44 }} />}
          <div className="nav-title truncate">{(compact || !large) && (compactTitle ?? title)}</div>
          <div className="row gap8" style={{ minWidth: 44, justifyContent: 'flex-end' }}>{(back || compact || !large || hero) && trailing}</div>
        </div>
      </div>
    </div>
  );
}
