import { useState } from 'react';
import { Link } from 'react-router';
import type { components } from '../api/schema';
import { SourceTag } from '../ui/atoms';
import { cx } from '../ui/cx';
import { itemPlace } from './links';

/**
 * An item a digest names, as a card that says what it is (owner's request, 2026-12-04): its
 * title, the first words of its own text, where it is from and how many replied, and its still
 * if it has one. The words are the item's own, never a model's. It opens the item, unless the
 * item has since gone.
 */
export function Cited({ cite }: { cite: components['schemas']['DigestCite'] }) {
  const [noStill, setNoStill] = useState(false);
  const from = [
    cite.origin,
    cite.replies > 0 &&
      `${cite.replies.toLocaleString('en-US')} ${cite.replies === 1 ? 'reply' : 'replies'}`,
  ].filter(Boolean);
  const className = cx(
    'grid grid-cols-[34px_minmax(0,1fr)_auto] items-start gap-x-10 rounded-6 bg-card px-10 py-8',
    cite.item_id !== null && 'text-ink hover:bg-line',
  );
  const cells = (
    <>
      <span className="pt-2">
        <SourceTag src={cite.source} icon={cite.icon} />
      </span>
      <span className="flex min-w-0 flex-col gap-2">
        <span className="truncate font-medium">{cite.title}</span>
        {cite.opening && (
          <span className="line-clamp-2 text-note text-pretty text-mute">{cite.opening}</span>
        )}
        {from.length > 0 && (
          <span className="truncate font-mono text-code text-mute">{from.join(' · ')}</span>
        )}
      </span>
      {cite.thumb && !noStill && (
        <img
          src={cite.thumb}
          alt=""
          loading="lazy"
          onError={() => {
            setNoStill(true);
          }}
          className="aspect-video w-112 rounded-4 border border-line object-cover"
        />
      )}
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
