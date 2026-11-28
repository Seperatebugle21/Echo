import { useEffect, useRef, useState, type ReactNode } from 'react';
import { Icon } from './Icon';

/** A round icon button used in page headers. */
export function GlassIconButton({ icon, label, onClick, size = 36, iconSize = 17, active, disabled, style, fill }: { icon: string; label: string; onClick?: (e: React.MouseEvent) => void; size?: number; iconSize?: number; active?: boolean; disabled?: boolean; style?: React.CSSProperties; fill?: boolean }) {
  return (
    <button className={`round-btn ${active ? 'active' : ''}`} aria-label={label} title={label} disabled={disabled} onClick={onClick} style={{ width: size, height: size, ...style }}>
      <Icon name={icon} size={iconSize} weight={2.2} fill={fill} />
    </button>
  );
}

interface PageProps {
  title?: string;
  /** Show the title in the page itself. */
  large?: boolean;
  back?: boolean;
  onBack?: () => void;
  trailing?: ReactNode;
  children: ReactNode;
  /** The page draws its own banner at the top (collections). */
  hero?: boolean;
  compactTitle?: string;
  onScroll?: (y: number) => void;
  titleAccessory?: ReactNode;
  subtitle?: ReactNode;
}

// A page inside the main panel: title row with actions, and a slim sticky
// header that appears once the title scrolls away.
export function Page({ title, large = true, trailing, children, hero, compactTitle, onScroll, titleAccessory, subtitle }: PageProps) {
  const ref = useRef<HTMLDivElement>(null);
  const [scrolled, setScrolled] = useState(0);
  useEffect(() => {
    const el = ref.current;
    if (!el) return;
    let frame = 0;
    const handler = () => { cancelAnimationFrame(frame); frame = requestAnimationFrame(() => { setScrolled(el.scrollTop); onScroll?.(el.scrollTop); }); };
    el.addEventListener('scroll', handler, { passive: true });
    return () => { el.removeEventListener('scroll', handler); cancelAnimationFrame(frame); };
  }, [onScroll]);
  const threshold = hero ? 220 : 56;
  const sticky = scrolled > threshold && !!(compactTitle ?? title);
  return (
    <div className="tab-page">
      <div className="scroll" ref={ref}>
        <div className={`page ${hero ? 'page-hero' : ''}`}>
          {!hero && large && title && (
            <div className="page-head">
              <div className="col grow" style={{ minWidth: 0 }}>
                <h1 className="large-title truncate">{title}</h1>
                {subtitle && <div className="secondary subhead" style={{ marginTop: 4 }}>{subtitle}</div>}
              </div>
              {titleAccessory}
              {trailing && <div className="row gap8">{trailing}</div>}
            </div>
          )}
          {children}
        </div>
      </div>
      <div className={`page-sticky ${sticky ? 'on' : ''}`} aria-hidden={!sticky}>
        <span className="title3 truncate grow">{compactTitle ?? title}</span>
        {trailing && <div className="row gap8">{trailing}</div>}
      </div>
    </div>
  );
}
