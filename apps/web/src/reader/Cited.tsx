import { useState } from 'react';
import { Link } from 'react-router';
import type { components } from '../api/schema';
import { SourceTag } from '../ui/atoms';
import { cx } from '../ui/cx';
import { itemPlace } from './links';

/**
 * An item a digest names, as a card that says what it is (owner's requests, 2026-12-04): its
 * picture on the left if it has one, its title, the first words of its own text, and where it
 * is from with how many replied. The words are the item's own, never a model's. It opens the
 * item, unless the item has since gone.
 */
export function Cited({ cite }: { cite: components['schemas']['DigestCite'] }) {
  const [noStill, setNoStill] = useState(false);
  const from = [
    cite.origin,
    cite.replies > 0 &&
      `${cite.replies.toLocaleString('en-US')} ${cite.replies === 1 ? 'reply' : 'replies'}`,
  ].filter(Boolean);
  const className = cx(
    'grid grid-cols-[96px_minmax(0,1fr)] items-start gap-x-12 rounded-6 bg-card p-8',
    cite.item_id !== null && 'text-ink hover:bg-line',
  );
  const pictured = cite.thumb && !noStill;
  const cells = (
    <>
      {/* Its picture, a video's still or an article's first one. Without one, its source's
          icon stands in the same place, so the cards line up. */}
      <span className="flex aspect-video items-center justify-center overflow-hidden rounded-4 border border-line bg-bg">
        {pictured ? (
          <img
            src={cite.thumb ?? undefined}
            alt=""
            loading="lazy"
            onError={() => {
              setNoStill(true);
            }}
            className="size-full object-cover"
          />
        ) : (
          <SourceTag src={cite.source} icon={cite.icon} />
        )}
      </span>
      <span className="flex min-w-0 flex-col gap-2">
        <span className="truncate font-medium">{cite.title}</span>
        {cite.opening && (
          <span className="line-clamp-2 text-note text-pretty text-mute">{cite.opening}</span>
        )}
        <span className="flex min-w-0 items-center gap-6 font-mono text-code text-mute">
          {/* Beside a picture, the source is said here. */}
          {pictured && <SourceTag src={cite.source} icon={cite.icon} />}
          <span className="truncate">{from.join(' · ')}</span>
        </span>
      </span>
    </>
  );
  return cite.item_id === null ? (
    <div className={className}>{cells}</div>
  ) : (
    <Link to={itemPlace(cite.item_id)} className={className}>
      {cells}
    </Link>
  );
}
