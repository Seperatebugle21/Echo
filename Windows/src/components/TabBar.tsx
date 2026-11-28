import { useLayoutEffect, useRef, useState } from 'react';
import { Glass } from './glass/Glass';
import { Icon } from './Icon';
import { t, useLanguage } from '../i18n';
import { useSettings, tabSymbol, tabTitle, type AppTab } from '../store/settings';
import { useUI } from '../store/ui';

// The iOS 26 tab bar: a floating Liquid Glass capsule. The selection is a soft
// pill that springs between tabs; dragging across the bar lifts a refracting lens.

export function TabBar() {
  useLanguage();
  const tabs = useSettings((s) => s.tabs);
  const current = useUI((s) => s.tab);
  const setTab = useUI((s) => s.setTab);
  const ref = useRef<HTMLDivElement>(null);
  const [pill, setPill] = useState({ x: 0, w: 0 });
  const [drag, setDrag] = useState<{ x: number; start: number } | null>(null);
  const index = Math.max(0, tabs.indexOf(current));

  useLayoutEffect(() => {
    const measure = () => {
      const el = ref.current?.querySelectorAll<HTMLElement>('.tab-item')[index];
      if (el) setPill({ x: el.offsetLeft, w: el.offsetWidth });
    };
    measure();
    const ro = new ResizeObserver(measure);
    if (ref.current) ro.observe(ref.current);
    return () => ro.disconnect();
  }, [index, tabs.length]);

  const itemAt = (clientX: number): AppTab | null => {
    const items = ref.current?.querySelectorAll<HTMLElement>('.tab-item');
    if (!items) return null;
    for (const [i, el] of [...items].entries()) {
      const b = el.getBoundingClientRect();
      if (clientX >= b.left && clientX <= b.right) return tabs[i];
    }
    return null;
  };

  const lensX = drag ? Math.max(0, Math.min((ref.current?.offsetWidth ?? 0) - pill.w, drag.x - pill.w / 2)) : pill.x;
  const dragging = drag && Math.abs(drag.x - drag.start) > 6;

  return (
    <div className="tabbar-wrap">
      <Glass radius="capsule" className="tabbar" as="nav" aria-label="Tabs"
        onPointerDown={(e) => {
          if (e.button !== 0) return;
          const b = ref.current!.getBoundingClientRect();
          (e.currentTarget as HTMLElement).setPointerCapture(e.pointerId);
          setDrag({ x: e.clientX - b.left, start: e.clientX - b.left });
        }}
        onPointerMove={(e) => {
          if (!drag) return;
          const b = ref.current!.getBoundingClientRect();
          setDrag({ ...drag, x: e.clientX - b.left });
        }}
        onPointerUp={(e) => {
          if (!drag) return;
          const tab = itemAt(e.clientX);
          setDrag(null);
          if (tab) setTab(tab);
        }}
        onPointerCancel={() => setDrag(null)}>
        <div className="tabbar-items" ref={ref}>
          <span className={`tab-pill ${dragging ? 'lifted' : ''}`} style={{ transform: `translateX(${lensX}px)`, width: pill.w }} />
          {tabs.map((tab) => {
            const selected = tab === current;
            return (
              <button key={tab} className={`tab-item ${selected ? 'selected' : ''}`} aria-current={selected ? 'page' : undefined} aria-label={t(tabTitle[tab])}
                onKeyDown={(e) => { if (e.key === 'Enter' || e.key === ' ') setTab(tab); }}>
                <Icon name={tabSymbol[tab]} size={22} weight={selected ? 2.4 : 2.1} fill={selected && /fill$/.test(tabSymbol[tab]) ? true : undefined} />
                <span className="tab-label">{t(tabTitle[tab])}</span>
              </button>
            );
          })}
        </div>
        {dragging && (
          <Glass radius="capsule" className="tab-lens" refraction={1.4} blur={0.5} clear style={{ transform: `translateX(${lensX - 6}px) scale(1.18)`, width: pill.w + 12 }} />
        )}
      </Glass>
    </div>
  );
}
