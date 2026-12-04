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
  // The picture is the card's left side, edge to edge, and sets its height (owner's request):
  // the words beside it are fitted to that.
  const className = cx(
    'flex h-90 overflow-hidden rounded-6 bg-card',
    cite.item_id !== null && 'text-ink hover:bg-line',
  );
  const pictured = cite.thumb && !noStill;
  const cells = (
    <>
      {/* A video's still, an article's first picture or its page's preview picture. Without
          one, its source's icon stands in the same place, so the cards line up. */}
      <span className="flex aspect-video h-full shrink-0 items-center justify-center bg-line">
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
      <span className="flex min-w-0 flex-1 flex-col justify-center gap-2 px-12">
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
