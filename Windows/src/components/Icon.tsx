import * as L from 'lucide-react';
import type { CSSProperties } from 'react';

// SF Symbol names (as used by the iOS app) mapped to matching glyphs.
type Entry = [L.LucideIcon, boolean?];
const map: Record<string, Entry> = {
  'house.fill': [L.House, true], house: [L.House],
  'heart.fill': [L.Heart, true], heart: [L.Heart],
  'star.fill': [L.Star, true], star: [L.Star],
  'play.fill': [L.Play, true], 'pause.fill': [L.Pause, true],
  'forward.fill': [L.FastForward, true], 'backward.fill': [L.Rewind, true],
  'forward.end.fill': [L.SkipForward, true], 'backward.end.fill': [L.SkipBack, true],
  shuffle: [L.Shuffle], repeat: [L.Repeat], 'repeat.1': [L.Repeat1],
  'list.bullet': [L.ListOrdered], 'music.note.list': [L.ListMusic], 'quote.bubble': [L.MessageSquareQuote], 'quote.bubble.fill': [L.MessageSquareQuote, true],
  'airplay.audio': [L.MonitorSpeaker], desktopcomputer: [L.Monitor], 'arrow.left.arrow.right': [L.ArrowLeftRight],
  'arrow.down.to.line': [L.ArrowDownToLine], 'arrow.up.to.line': [L.ArrowUpToLine],
  'text.line.first.and.arrowtriangle.forward': [L.ListStart], 'text.line.last.and.arrowtriangle.forward': [L.ListEnd], 'app.badge.fill': [L.LayoutGrid, true], 'hifispeaker': [L.Speaker],
  'music.note': [L.Music2], 'square.stack.fill': [L.Layers, true], 'square.stack': [L.Layers],
  magnifyingglass: [L.Search], 'gearshape.fill': [L.Settings], gearshape: [L.Settings],
  'arrow.down.circle': [L.CircleArrowDown], 'arrow.down.circle.fill': [L.CircleArrowDown, true],
  'dot.radiowaves': [L.Podcast], podcast: [L.Podcast],
  ellipsis: [L.Ellipsis], plus: [L.Plus], 'plus.circle': [L.CirclePlus], 'plus.circle.fill': [L.CirclePlus, true],
  'chevron.left': [L.ChevronLeft], 'chevron.right': [L.ChevronRight], 'chevron.down': [L.ChevronDown], 'chevron.up': [L.ChevronUp],
  xmark: [L.X], 'xmark.circle.fill': [L.CircleX, true], checkmark: [L.Check], 'checkmark.circle.fill': [L.CircleCheck, true],
  trash: [L.Trash2], pencil: [L.Pencil], sparkles: [L.Sparkles], clock: [L.Clock], waveform: [L.AudioLines],
  link: [L.Link], folder: [L.Folder], 'folder.open': [L.FolderOpen], download: [L.Download],
  'speaker.wave.2.fill': [L.Volume2], 'speaker.fill': [L.Volume1], 'speaker.slash.fill': [L.VolumeX],
  moon: [L.Moon], timer: [L.Timer], 'slider.vertical.3': [L.SlidersVertical], 'slider.horizontal.3': [L.SlidersHorizontal],
  paintbrush: [L.Paintbrush], globe: [L.Globe], 'info.circle.fill': [L.Info], hammer: [L.Hammer],
  'arrow.up.right': [L.ArrowUpRight], 'arrow.clockwise': [L.RefreshCw], 'diamond.fill': [L.Gem], 'dice.fill': [L.Dices],
  'sun.max.fill': [L.Sun], 'clock.arrow.circlepath': [L.History], 'chart.bar.fill': [L.ChartColumn], 'chart.line.uptrend.xyaxis': [L.TrendingUp], photo: [L.Image],
  'person.fill': [L.User], 'person.2.fill': [L.Users], 'person.crop.square': [L.SquareUser], 'text.quote': [L.TextQuote],
  'text.badge.minus': [L.FileX2], 'trash.fill': [L.Trash2], 'exclamationmark.triangle.fill': [L.TriangleAlert],
  'externaldrive': [L.HardDrive], 'archivebox': [L.Archive], 'line.3.horizontal': [L.GripVertical], 'arrow.up.arrow.down': [L.ArrowUpDown],
  'text.bubble': [L.Captions], bell: [L.Bell], 'bell.fill': [L.BellRing, true], bookmark: [L.Bookmark], 'bookmark.fill': [L.Bookmark, true],
  'gobackward.15': [L.RotateCcw], 'goforward.30': [L.RotateCw], 'square.grid.2x2.fill': [L.LayoutGrid, true], 'play.rectangle.fill': [L.CirclePlay],
  safari: [L.Compass], 'square.and.arrow.down': [L.Import], 'square.and.arrow.up': [L.Share], 'doc.on.doc': [L.Copy],
  'text.insert': [L.ListStart], 'text.append': [L.ListEnd], 'list.bullet.indent': [L.ListPlus], disc: [L.Disc3],
  'wand.and.stars': [L.WandSparkles], 'paperplane.fill': [L.Send, true], 'mic.fill': [L.Mic], 'stop.fill': [L.Square, true],
  'circle.fill': [L.Circle, true], circle: [L.Circle], 'minus.circle.fill': [L.CircleMinus, true], tag: [L.Tag],
  'eye': [L.Eye], 'eye.slash': [L.EyeOff], 'arrow.uturn.backward': [L.Undo2], 'keyboard': [L.Keyboard], 'monitor': [L.Monitor],
  'cpu': [L.Cpu], 'bolt.fill': [L.Zap, true], 'lock.fill': [L.Lock, true], 'key.fill': [L.KeyRound], 'film': [L.Film],
  'rectangle.portrait.and.arrow.right': [L.LogOut], 'calendar': [L.Calendar], 'square.and.pencil': [L.SquarePen],
  'iphone': [L.Smartphone], 'laptopcomputer.and.iphone': [L.MonitorSmartphone], 'qrcode': [L.QrCode], 'qrcode.viewfinder': [L.ScanQrCode], 'wifi': [L.Wifi],
  'music.mic': [L.MicVocal], 'radio': [L.Radio], 'flame.fill': [L.Flame, true], 'leaf.fill': [L.Leaf, true],
  // Echo Online
  'hand.raised.fill': [L.Hand], 'person.2': [L.Users], 'person.badge.plus': [L.UserPlus], 'person.badge.minus': [L.UserMinus], 'tray': [L.Inbox], 'tray.fill': [L.Inbox],
  'tray.and.arrow.down.fill': [L.InboxIcon], 'paperplane': [L.Send], 'trophy.fill': [L.Trophy, true], 'crown.fill': [L.Crown, true],
  'pin.fill': [L.Pin, true], 'pin.slash': [L.PinOff], 'number': [L.Hash], 'at': [L.AtSign], 'phone.fill': [L.Phone, true],
  'envelope.fill': [L.Mail], 'server.rack': [L.Server], 'apple.logo': [L.Apple, true], 'arrow.up.circle.fill': [L.CircleArrowUp, true],
  'dot.radiowaves.left.and.right': [L.RadioTower], 'clock.fill': [L.Clock, true], 'text.badge.plus': [L.ListPlus], 'play.circle.fill': [L.CirclePlay],
  'message.fill': [L.MessageCircle, true],
  icloud: [L.Cloud], 'icloud.slash': [L.CloudOff], 'arrow.triangle.merge': [L.Merge], 'minus.circle': [L.CircleMinus],
};

/** SF-style filled circles with a knocked-out glyph (checkmark.circle.fill, ...). */
const circleGlyphs: Record<string, string> = {
  'checkmark.circle.fill': 'M7.5 12.5l3 3 6-6.5',
  'xmark.circle.fill': 'M8.5 8.5l7 7M15.5 8.5l-7 7',
  'plus.circle.fill': 'M12 7.5v9M7.5 12h9',
  'minus.circle.fill': 'M7.5 12h9',
  'arrow.down.circle.fill': 'M12 7v9.5M8 12.5l4 4 4-4',
  'play.circle.fill': 'M10 8.5v7l5.5-3.5z',
};

export function Icon({ name, size = 20, weight = 2.1, className, style, fill }: { name: string; size?: number; weight?: number; className?: string; style?: CSSProperties; fill?: boolean }) {
  if (circleGlyphs[name]) {
    const id = 'k' + name.replace(/\W/g, '');
    return (
      <svg width={size} height={size} viewBox="0 0 24 24" className={className} style={style} aria-hidden>
        <mask id={id}><rect width="24" height="24" fill="#fff" /><path d={circleGlyphs[name]} stroke="#000" strokeWidth={2.4} strokeLinecap="round" strokeLinejoin="round" fill={name.startsWith('play') ? '#000' : 'none'} /></mask>
        <circle cx="12" cy="12" r="10.5" fill="currentColor" mask={`url(#${id})`} />
      </svg>
    );
  }
  const [Component, filled] = map[name] ?? [L.Circle];
  const solid = fill ?? filled;
  return (
    <Component
      size={size}
      strokeWidth={solid ? Math.min(weight, 1.6) : weight}
      fill={solid ? 'currentColor' : 'none'}
      className={className}
      style={style}
      aria-hidden
      absoluteStrokeWidth={false}
    />
  );
}
