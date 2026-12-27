import { useState } from 'react';
import type { Book } from '../api/client';
import { cx } from '../ui/cx';

/**
 * A book's cover: its picture, or one drawn from its title and author. It is beside those words
 * wherever it is shown, so it says nothing itself.
 */
export function Cover({
  book,
  src = book.cover,
  className,
}: {
  book: Pick<Book, 'title' | 'author' | 'cover'>;
  src?: string | null;
  className?: string;
}) {
  // By its address, so that another cover chosen after one that failed is tried.
  const [failed, setFailed] = useState<string | null>(null);
  return (
    <span
      aria-hidden="true"
      className={cx(
        '@container relative block aspect-2/3 overflow-hidden rounded-4 bg-card text-ink shadow-lg ring-1 ring-line',
        className,
      )}
    >
      {src && src !== failed ? (
        <img
          src={src}
          alt=""
          onError={() => {
            setFailed(src);
          }}
          className="size-full object-cover"
        />
      ) : (
        <span className="flex size-full flex-col justify-between border-l-8 border-line p-8">
          <span className="line-clamp-5 leading-title font-semibold wrap-anywhere @min-[150px]:text-title">
            {book.title}
          </span>
          <span className="line-clamp-2 text-meta text-mute">{book.author}</span>
        </span>
      )}
    </span>
  );
}
