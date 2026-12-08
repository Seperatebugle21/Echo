import { forwardRef, useCallback, useEffect, useId, useLayoutEffect, useRef, useState, type CSSProperties, type ReactNode } from 'react';
import { displacementMap, specularMap } from './displacement';
import { useSettings } from '../../store/settings';
import { isAndroid } from '../../lib/bridge';

// Liquid Glass. A real refracting surface: the backdrop is blurred, bent along a
// convex rim (SVG displacement map), saturated, and lit with a specular edge.
// Interactive glass lights up under the pointer and swells when pressed, like iOS 26.

export interface GlassProps extends Omit<React.HTMLAttributes<HTMLElement>, 'style'> {
  as?: 'div' | 'button' | 'nav' | 'span';
  /** Corner radius in px, or "capsule" for fully round ends. */
  radius?: number | 'capsule';
  interactive?: boolean;
  /** 0 disables refraction; 1 is the default strength. */
  refraction?: number;
  blur?: number;
  tint?: string;
  style?: CSSProperties;
  className?: string;
  children?: ReactNode;
  disabled?: boolean;
  type?: 'button' | 'submit';
  /** Clear glass (no tint), as used over artwork. */
  clear?: boolean;
  title?: string;
}

const supportsSVGBackdrop = (() => {
  // Chromium renders SVG filters in backdrop-filter; other engines fall back to frosted glass.
  return typeof navigator !== 'undefined' && /Chrome\//.test(navigator.userAgent);
})();

export const Glass = forwardRef<HTMLElement, GlassProps>(function Glass(
  { as = 'div', radius = 20, interactive = false, refraction = 1, blur = 4, tint, style, className = '', children, clear, onPointerMove, onPointerDown, onPointerLeave, ...rest },
  forwardedRef,
) {
  const chosen = useSettings((s) => s.liquidGlass);
  // Phones get frosted glass: the same look without the refraction filters.
  const mode = isAndroid ? 'frosted' : chosen;
  const id = useId().replace(/[^a-zA-Z0-9_-]/g, '');
  const filterId = `lg-${id}`;
  const ref = useRef<HTMLElement | null>(null);
  const [size, setSize] = useState({ w: 0, h: 0 });
  const [pressed, setPressed] = useState(false);
  const refract = mode === 'refraction' && supportsSVGBackdrop && refraction > 0;

  const setRef = useCallback((node: HTMLElement | null) => {
    ref.current = node;
    if (typeof forwardedRef === 'function') forwardedRef(node);
    else if (forwardedRef) forwardedRef.current = node;
  }, [forwardedRef]);

  useLayoutEffect(() => {
    const node = ref.current;
    if (!node) return;
    const update = () => {
      const w = Math.round(node.offsetWidth), h = Math.round(node.offsetHeight);
      setSize((s) => (s.w === w && s.h === h ? s : { w, h }));
    };
    update();
    const ro = new ResizeObserver(update);
    ro.observe(node);
    return () => ro.disconnect();
  }, []);

  useEffect(() => {
    if (!pressed) return;
    const up = () => setPressed(false);
    window.addEventListener('pointerup', up);
    window.addEventListener('pointercancel', up);
    return () => { window.removeEventListener('pointerup', up); window.removeEventListener('pointercancel', up); };
  }, [pressed]);

  const r = radius === 'capsule' ? Math.min(size.w, size.h) / 2 : Math.min(radius, Math.min(size.w, size.h) / 2 || radius);
  const bezel = Math.max(6, Math.min(r * 0.9 + 4, Math.min(size.w, size.h) / 2, 30));
  const ready = size.w > 2 && size.h > 2;
  const map = refract && ready ? displacementMap(size.w, size.h, r, bezel) : null;
  const spec = ready ? specularMap(size.w, size.h, r, bezel) : null;
  // Refraction strength in pixels, proportional to the rim.
  const scale = Math.round(bezel * 1.5 * refraction);

  const backdrop = refract && map
    ? `url(#${filterId}) saturate(1.65) brightness(1.04)`
    : `blur(${Math.max(14, blur * 6)}px) saturate(1.8)`;

  const Tag = as as any;
  return (
    <Tag
      ref={setRef}
      className={`glass ${interactive ? 'glass-interactive' : ''} ${pressed ? 'is-pressed' : ''} ${clear ? 'glass-clear' : ''} ${className}`}
      style={{
        borderRadius: radius === 'capsule' ? 9999 : radius,
        backdropFilter: backdrop,
        WebkitBackdropFilter: backdrop,
        ...(tint ? { ['--glass-tint' as any]: tint } : {}),
        ...style,
      }}
      onPointerMove={(e: React.PointerEvent<HTMLElement>) => {
        if (interactive && ref.current) {
          const b = ref.current.getBoundingClientRect();
          ref.current.style.setProperty('--mx', `${e.clientX - b.left}px`);
          ref.current.style.setProperty('--my', `${e.clientY - b.top}px`);
        }
        onPointerMove?.(e);
      }}
      onPointerDown={(e: React.PointerEvent<HTMLElement>) => { if (interactive && e.button === 0) setPressed(true); onPointerDown?.(e); }}
      onPointerLeave={(e: React.PointerEvent<HTMLElement>) => { onPointerLeave?.(e); }}
      {...rest}
    >
      {refract && map && (
        <svg className="glass-filter" width="0" height="0" aria-hidden focusable="false">
          <filter id={filterId} x="0" y="0" width={size.w} height={size.h} filterUnits="userSpaceOnUse" colorInterpolationFilters="sRGB">
            <feGaussianBlur in="SourceGraphic" stdDeviation={blur} result="blurred" />
            <feImage href={map} x="0" y="0" width={size.w} height={size.h} preserveAspectRatio="none" result="map" />
            <feDisplacementMap in="blurred" in2="map" scale={scale} xChannelSelector="R" yChannelSelector="G" />
          </filter>
        </svg>
      )}
      {spec && <span className="glass-specular" aria-hidden style={{ backgroundImage: `url(${spec})`, borderRadius: 'inherit' }} />}
      {interactive && <span className="glass-glow" aria-hidden />}
      {children}
    </Tag>
  );
});
