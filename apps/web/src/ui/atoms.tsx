import { useState, type ComponentProps } from 'react';
import { cx } from './cx';
import { SOURCE_ICONS } from './sourceIcons';

export type Tone = 'accent' | 'ink' | 'a2' | 'a3' | 'a4' | 'ok' | 'line';

const TEXT: Record<Tone, string> = {
  accent: 'text-accent',
  ink: 'text-ink',
  a2: 'text-a2',
  a3: 'text-a3',
  a4: 'text-a4',
  ok: 'text-ok',
  line: 'text-line',
};

const BG: Record<Tone, string> = {
  accent: 'bg-accent',
  ink: 'bg-ink',
  a2: 'bg-a2',
  a3: 'bg-a3',
  a4: 'bg-a4',
  ok: 'bg-ok',
  line: 'bg-line',
};

export const SOURCES = {
  X: { name: 'X', tone: 'ink' },
  HN: { name: 'Hacker News', tone: 'a2' },
  YT: { name: 'YouTube', tone: 'a4' },
  RSS: { name: 'RSS', tone: 'a2' },
  WEB: { name: 'Web pages', tone: 'a2' },
  NL: { name: 'Newsletters', tone: 'a2' },
} as const satisfies Record<string, { name: string; tone: Tone }>;

export type Source = keyof typeof SOURCES;

/** Marks words a model wrote or a match it judged, never a feature or a control. */
export function AiBadge() {
  return <span className="rounded-4 bg-ai px-4 py-2 text-label font-semibold text-bg">AI</span>;
}

/** A model is at work: a cursor, still for whoever asked for less motion. */
export function Writing() {
  return (
    <span
      aria-hidden="true"
      className="inline-block h-14 w-6 flex-none animate-pulse rounded-2 bg-ai align-middle motion-reduce:animate-none"
    />
  );
}

export function SectionLabel({
  as: Tag = 'div',
  className,
  ...rest
}: ComponentProps<'div'> & { as?: 'div' | 'h2' | 'h3' }) {
  return <Tag className={cx('text-sm font-semibold text-mute', className)} {...rest} />;
}

/**
 * Where something came from: its site's own icon, or else the source's mark in the source's
 * colour (owner's decision, 2026-11-15; the handoff has a two- or three-letter code here). The
 * full name is read to screen readers and shown on hover. `inheritSize` is for metadata lines,
 * where the icon is the size of the line's text.
 */
export function SourceTag({
  src,
  icon,
  inheritSize = false,
}: {
  src: Source;
  /** Where the site's own icon is, at Munim's server. Without one, or if it cannot be had,
   * the source's mark is drawn. */
  icon?: string | null;
  inheritSize?: boolean;
}) {
  const { name, tone } = SOURCES[src];
  const [failed, setFailed] = useState(false);
  // 24 px in a list (owner's request, 2026-12-06: smaller, it looked lost), in a column only
  // as wide as itself, whose heading is read out and not written; 12 in a line of metadata.
  const size = inheritSize ? 'size-12' : 'size-24';
  const own = Boolean(icon) && !failed;
  return (
    // The name is shown on hover as well as read out: an icon alone can be unfamiliar.
    <span
      title={name}
      className={cx('inline-flex flex-col items-start gap-2 align-middle', TEXT[tone])}
    >
      {icon && own ? (
        <img
          src={icon}
          alt=""
          className={cx(size, 'rounded-2')}
          onError={() => {
            setFailed(true);
          }}
        />
      ) : (
        <svg viewBox="0 0 24 24" fill="currentColor" aria-hidden="true" className={size}>
          <path d={SOURCE_ICONS[src]} />
        </svg>
      )}
      {/* A feed's own icon does not say it is a feed, so it is labelled (owner's request).
          Not in a line of metadata, which names the feed beside it. */}
      {src === 'RSS' && own && !inheritSize && (
        <span aria-hidden="true" className="text-micro leading-none">
          RSS
        </span>
      )}
      <span className="sr-only">{name}</span>
    </span>
  );
}

export function StatusDot({ tone, size = 6 }: { tone: Tone; size?: 6 | 7 }) {
  return (
    <span
      className={cx(
        'inline-block shrink-0 rounded-pill',
        size === 7 ? 'size-7' : 'size-6',
        BG[tone],
      )}
    />
  );
}

/** The colours a highlight can have, by the names the server knows them by. */
export const COLOURS = {
  amber: { name: 'Amber', mark: 'bg-mark', dot: 'bg-amber' },
  blue: { name: 'Blue', mark: 'bg-mark-blue', dot: 'bg-a2' },
  red: { name: 'Red', mark: 'bg-mark-red', dot: 'bg-a3' },
  violet: { name: 'Violet', mark: 'bg-mark-violet', dot: 'bg-a4' },
} as const;
export type Colour = keyof typeof COLOURS;

export function Highlight({
  colour = 'amber',
  ...rest
}: ComponentProps<'mark'> & { colour?: Colour }) {
  return (
    <mark
      className={cx('rounded-2 box-decoration-clone px-2 py-2 text-inherit', COLOURS[colour].mark)}
      {...rest}
    />
  );
}

/** One of the four colours to pick, or none where that is a choice (`any`). */
export function ColourDots({
  label,
  value,
  onPick,
}: {
  label: string;
  value: Colour | null;
  onPick: (colour: Colour) => void;
}) {
  return (
    <div role="group" aria-label={label} className="flex">
      {(Object.keys(COLOURS) as Colour[]).map((colour) => (
        <button
          key={colour}
          type="button"
          aria-label={COLOURS[colour].name}
          title={COLOURS[colour].name}
          aria-pressed={value === colour}
          onClick={() => {
            onPick(colour);
          }}
          className="group grid size-28 cursor-pointer place-items-center"
        >
          <span
            className={cx(
              'size-16 rounded-pill ring-offset-2 ring-offset-panel group-aria-pressed:ring-2 group-aria-pressed:ring-ink',
              COLOURS[colour].dot,
            )}
          />
        </button>
      ))}
    </div>
  );
}

/**
 * A word a search matched, marked where it is. The one the owner has stepped to is outlined.
 * `data-found` is how the thread pane counts them and finds where they are.
 */
export function Found(props: ComponentProps<'mark'>) {
  return (
    <mark
      data-found
      // Ink, whatever the text around it: a match in a muted quotation must still be readable.
      className="rounded-2 bg-found box-decoration-clone px-2 py-2 text-ink data-current:outline data-current:outline-a2"
      {...props}
    />
  );
}

/** Sits above a row's stretched RowButton, hence relative z-1. */
export function SaveDot({ saved, onToggle }: { saved: boolean; onToggle: () => void }) {
  return (
    <button
      type="button"
      aria-label="Save"
      aria-pressed={saved}
      onClick={onToggle}
      // The mark is small; the square that takes the click is 28 px.
      className={cx(
        "relative z-1 flex size-16 cursor-pointer items-center justify-center after:absolute after:-inset-6 after:content-['']",
        saved ? 'text-accent' : 'text-dim hover:text-mute',
      )}
    >
      <svg aria-hidden="true" viewBox="0 0 12 14" className="h-14 w-12">
        <path
          d="M2 1.5h8v11L6 9.6l-4 2.9z"
          fill={saved ? 'currentColor' : 'none'}
          stroke="currentColor"
          strokeWidth="1.4"
          strokeLinejoin="round"
        />
      </svg>
    </button>
  );
}

/**
 * The small picture in a row: the item's own still if it has one, and a striped placeholder
 * naming its kind if it has none or it cannot be loaded. Sits above a row's stretched RowButton.
 */
export function MediaThumb({
  kind,
  src,
  onClick,
}: {
  kind: 'Video' | 'Image';
  src?: string | null;
  onClick: () => void;
}) {
  const [failed, setFailed] = useState(false);
  return (
    <button
      type="button"
      onClick={onClick}
      className="stripes relative z-1 flex h-28 w-40 flex-none cursor-zoom-in items-center justify-center overflow-hidden rounded-4 border border-line hover:border-accent"
    >
      {src && !failed ? (
        <img
          src={src}
          alt=""
          loading="lazy"
          onError={() => {
            setFailed(true);
          }}
          className="size-full object-cover"
        />
      ) : (
        <span aria-hidden="true" className="rounded-2 bg-bg px-4 text-label text-mute">
          {kind === 'Video' ? 'Video' : 'Image'}
        </span>
      )}
      <span className="sr-only">Preview {kind.toLowerCase()}</span>
    </button>
  );
}

/** A key on the keyboard. */
export function Kbd(props: ComponentProps<'kbd'>) {
  return (
    <kbd
      className="rounded-4 border border-line bg-card px-4 font-mono text-code text-ink"
      {...props}
    />
  );
}
