import { Link } from 'react-router';
import { SourceTag, type Source } from './atoms';
import { cx } from './cx';

/** A source's number, in an answer's text and beside the source. */
export const CITE =
  'min-w-18 rounded-4 bg-ai-chip px-4 py-2 text-center text-code font-semibold text-ai';

/**
 * One cited item. With `index` it is a numbered citation with its origin; without, a plain item
 * reference. With `quote` it shows the words of the item that were relied on, under its title
 * or, if no title is given, in its place. With `to` the whole row is a link there.
 */
export function CitationRow({
  index,
  src,
  title,
  quote,
  from,
  icon,
  to,
  surface = 'bg',
  id,
}: {
  /** What a number in the text brings into view. */
  id?: string;
  index?: number;
  src: Source;
  /** Where the icon of the item's site is, at the server. */
  icon?: string | null;
  title?: string;
  quote?: string;
  from?: string;
  to?: string;
  surface?: 'bg' | 'card';
}) {
  const className = cx(
    // Centred, not on the baseline: the source is an icon, which has none.
    'grid items-center gap-x-8 rounded-5',
    index === undefined
      ? 'grid-cols-[34px_minmax(0,1fr)] px-8 py-8'
      : '-mx-8 min-h-32 grid-cols-[20px_16px_minmax(0,1fr)_auto] px-8 py-4 focus:bg-card',
    surface === 'bg' ? 'bg-bg' : 'bg-card',
    to && cx('text-ink', surface === 'bg' ? 'hover:bg-card' : 'hover:bg-line'),
  );
  const cells = (
    <>
      {index !== undefined && <span className={CITE}>{index}</span>}
      <span className={cx(index !== undefined && '[&_:is(img,svg)]:size-16')}>
        <SourceTag src={src} icon={icon} inheritSize={index !== undefined} />
      </span>
      <span className="flex min-w-0 flex-col gap-2">
        {title && <span className="truncate">{title}</span>}
        {quote && <span className={cx('text-pretty', title && 'text-mute')}>“{quote}”</span>}
      </span>
      {index !== undefined && <span className="text-meta text-mute">{from}</span>}
    </>
  );
  return to ? (
    <Link id={id} to={to} className={className}>
      {cells}
    </Link>
  ) : (
    <div id={id} tabIndex={id ? -1 : undefined} className={className}>
      {cells}
    </div>
  );
}
