import { useState, type ReactNode } from 'react';
import { cx } from '../ui/cx';

/**
 * A video's description, four lines of it until the owner asks for the rest (owner's request,
 * 2026-12-06): a long one stood between the video and its transcript. The server says which
 * descriptions are long enough to fold. `open` is how it starts: open already if what the
 * item was opened at is in it.
 */
export function Described({
  open: opened = false,
  children,
}: {
  open?: boolean;
  children: ReactNode;
}) {
  const [open, setOpen] = useState(opened);
  return (
    <div className="flex flex-col gap-4">
      {/* Cut by lines of the reading size, and faded out rather than cut through a line. */}
      <div
        className={cx(
          'w-full text-read leading-read',
          !open && 'max-h-[4lh] overflow-hidden mask-b-from-40%',
        )}
      >
        {children}
      </div>
      {/* A line across with a caret in its middle, not a button with words (owner's request,
          2026-12-06): it folds and unfolds, and says which to a screen reader. */}
      <button
        type="button"
        aria-expanded={open}
        aria-label={open ? 'Show less' : 'Show more'}
        className="flex h-24 w-full cursor-pointer items-center gap-10 text-mute hover:text-ink"
        onClick={() => {
          setOpen(!open);
        }}
      >
        <span className="h-px flex-1 bg-line" />
        <svg
          viewBox="0 0 16 16"
          aria-hidden="true"
          className={cx('size-14 fill-none stroke-current stroke-2', open && 'rotate-180')}
        >
          <path d="M3 6l5 5 5-5" strokeLinecap="round" strokeLinejoin="round" />
        </svg>
        <span className="h-px flex-1 bg-line" />
      </button>
    </div>
  );
}
