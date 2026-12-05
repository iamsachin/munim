import { useState, type ReactNode } from 'react';
import { Button } from '../ui/Button';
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
    <div className="flex flex-col items-start gap-6">
      {/* Cut by lines of the reading size, and faded out rather than cut through a line. */}
      <div
        className={cx(
          'w-full text-read leading-read',
          !open && 'max-h-[4lh] overflow-hidden mask-b-from-40%',
        )}
      >
        {children}
      </div>
      <Button
        aria-expanded={open}
        onClick={() => {
          setOpen(!open);
        }}
      >
        {open ? 'Show less' : 'Show more'}
      </Button>
    </div>
  );
}
