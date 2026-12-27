import {
  useRef,
  useState,
  type ComponentProps,
  type CSSProperties,
  type MouseEvent,
  type PointerEvent,
  type ReactNode,
} from 'react';
import { flushSync } from 'react-dom';
import { Link, useNavigate } from 'react-router';
import type { Book, Item } from '../api/client';
import { Button, buttonClass } from '../ui/Button';
import { cx } from '../ui/cx';
import { readingTime } from './book';
import { bookPlace } from './BookForms';
import { Cover } from './Cover';
import { itemPlace } from './links';
import { Picture } from './Picture';
import { started } from './progress';
import { LEAST, MOST, STEP, takes } from './sitting';
import type { Sat } from './useSitting';

/** The strip's length in hundredths for so many minutes: the longest leaves room for the
 * handle, and the shortest for an item. */
const FIRST = 4;
const SPAN = 88;
const lengthOf = (minutes: number) => FIRST + (minutes / MOST) * SPAN;
const within = (minutes: number) => Math.max(LEAST, Math.min(MOST, minutes));

/** Why an item is there, in a few words. */
function reasonFor(item: Item): string {
  if (started(item)) return `You are ${String(Math.round(item.progress * 100))}% through`;
  if (item.replies > 0) {
    return `${item.replies.toLocaleString('en-US')} ${item.replies === 1 ? 'reply' : 'replies'}`;
  }
  return item.later_at ? 'In Read later' : 'New';
}

/** Opens an item with its picture growing into the pane it is read in, where the browser can. */
function useGrow() {
  const navigate = useNavigate();
  return (event: MouseEvent<HTMLAnchorElement>, id: number) => {
    // A new tab or window is the browser's own business.
    if (event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return;
    const picture = event.currentTarget.querySelector<HTMLElement>('[data-picture]');
    if (!picture || !('startViewTransition' in document)) return;
    event.preventDefault();
    picture.style.viewTransitionName = 'opened';
    let pane: HTMLElement | null = null;
    const moving = document.startViewTransition(() => {
      flushSync(() => void navigate(itemPlace(id)));
      pane = document.querySelector<HTMLElement>('aside[aria-label="Thread"]');
      if (pane) pane.style.viewTransitionName = 'opened';
    });
    const done = () => {
      if (pane) pane.style.viewTransitionName = '';
    };
    void moving.finished.then(done, done);
  };
}

function Slab({
  title,
  minutes,
  says,
  dim,
  read,
  picture,
  link,
  onSwap,
}: {
  title: string;
  minutes: number;
  /** Why it is there, or what became of it. */
  says: string;
  dim: boolean;
  /** How far it is read, from 0 to 1; 0 draws no line. */
  read: number;
  picture: ReactNode;
  link: Pick<ComponentProps<typeof Link>, 'to' | 'state' | 'onClick'>;
  onSwap: () => void;
}) {
  return (
    <div
      className="slab group @container relative overflow-hidden rounded-20"
      style={{ '--n': minutes } as CSSProperties}
    >
      <Link {...link} title={title} className="absolute inset-0 text-ink -outline-offset-4">
        <span className={cx('block size-full', dim && 'opacity-45')}>{picture}</span>
        {/* Its minutes lie at the top and its title at the foot. One too narrow for that has its
            title upright, as on the spine of a book, until it opens up. */}
        <span className="absolute inset-x-2 top-8 truncate rounded-pill bg-scrim py-2 text-center text-code font-semibold @min-[72px]:right-auto @min-[72px]:left-8 @min-[72px]:px-8 @min-[72px]:text-sm">
          {minutes} min
        </span>
        <span
          aria-hidden="true"
          className="absolute top-80 bottom-8 left-1/2 -translate-x-1/2 truncate rounded-14 bg-scrim px-4 py-8 font-semibold [writing-mode:vertical-rl] @min-[144px]:hidden"
        >
          {title}
        </span>
        <span className="absolute inset-x-8 bottom-8 flex flex-col gap-2 rounded-14 bg-scrim px-16 py-8 opacity-0 @min-[144px]:opacity-100">
          <span className="line-clamp-2 text-read leading-title font-semibold text-pretty">
            {title}
          </span>
          <span className="truncate text-note text-mute">{says}</span>
        </span>
        {read > 0 && (
          <span aria-hidden="true" className="absolute inset-x-0 bottom-0 h-4 bg-scrim">
            <span className="block h-full bg-accent" style={{ width: `${String(read * 100)}%` }} />
          </span>
        )}
      </Link>
      <Button
        aria-label={`Swap: ${title}`}
        onClick={onSwap}
        className="absolute top-8 right-8 rounded-pill! bg-bg opacity-0 group-focus-within:opacity-100 group-hover:opacity-100"
      >
        Swap
      </Button>
    </div>
  );
}

/**
 * How long the owner has, and what fits in it: a strip of pictures, each as wide as the minutes
 * it takes, pulled longer or shorter by its handle (owner's choice of several, 2026-12-27).
 */
export function Stretch({ sat, books }: { sat: Sat; books: readonly Book[] }) {
  const grow = useGrow();
  const strip = useRef<HTMLDivElement>(null);
  // The minutes under the pointer while the handle is held, between the steps it is kept in.
  const [held, setHeld] = useState<number | null>(null);
  // How far from the handle's middle it was taken, so that it does not jump to the pointer.
  const off = useRef(0);
  const [stuck, setStuck] = useState(false);
  const { minutes, items, opened } = sat;
  // Its part of the sitting, and the book as it now stands: it may have been taken off the shelf.
  const part = sat.book;
  const book = part && books.find((one) => one.id === part.id);
  const read = !!book && (part.done || book.shelf === 'done' || book.at >= part.to);
  const total = items.reduce((n, item) => n + takes(item), 0) + (book ? part.minutes : 0);
  const count = items.length + (book ? 1 : 0);
  const spare = Math.max(0, minutes - total);
  const next = items.find((item) => !opened(item));

  const at = (event: PointerEvent) => {
    const box = strip.current?.getBoundingClientRect();
    if (!box) return minutes;
    return ((((event.clientX - box.left) / box.width) * 100 - FIRST) / SPAN) * MOST;
  };
  const change = (to: number) => {
    setStuck(false);
    if (to !== minutes) sat.setMinutes(to);
  };
  const letGo = () => {
    setHeld(null);
  };

  return (
    <section aria-label="A sitting" className="flex flex-col gap-16">
      <div
        ref={strip}
        data-held={held === null ? undefined : ''}
        style={{ '--w': `${String(lengthOf(held ?? minutes))}%` } as CSSProperties}
        className="strip-length strip-minutes relative h-340 rounded-20 bg-panel"
      >
        {(held ?? minutes) <= MOST - 2 * STEP && (
          <p className="absolute top-1/2 right-24 left-[calc(var(--w)+80px)] -translate-y-1/2 text-right text-balance text-mute">
            Pull the handle for more time
          </p>
        )}
        <div className="absolute inset-y-0 left-0 flex w-(--w) gap-4 overflow-hidden rounded-20 bg-spare">
          {items.map((item) => (
            <Slab
              key={item.id}
              title={item.title}
              minutes={takes(item)}
              says={opened(item) ? 'Opened' : reasonFor(item)}
              dim={opened(item)}
              read={started(item) ? item.progress : 0}
              picture={
                <Picture
                  src={item.picture}
                  source={item.source}
                  icon={item.icon}
                  high
                  className="size-full"
                />
              }
              link={{
                to: itemPlace(item.id),
                onClick: (event) => {
                  sat.open(item.id);
                  grow(event, item.id);
                },
              }}
              onSwap={() => {
                setStuck(!sat.swap(item.id));
              }}
            />
          ))}
          {book && (
            <Slab
              title={book.title}
              minutes={part.minutes}
              says={
                read
                  ? 'Read'
                  : book.at > part.from
                    ? `${readingTime(part.to - book.at)} to go`
                    : part.says
              }
              dim={read}
              read={book.at / Math.max(1, book.letters)}
              // The title is on the slab already, so a drawn cover is left without.
              picture={
                <Cover
                  book={{ ...book, title: '', author: '' }}
                  className="aspect-auto! size-full rounded-20! shadow-none!"
                />
              }
              link={{
                to: bookPlace(book.id),
                state: { until: part.to },
                onClick: sat.openBook,
              }}
              onSwap={() => {
                setStuck(false);
                sat.swapBook();
              }}
            />
          )}
          {spare > 0 && (
            <span
              style={{ flex: `${String(spare)} 1 0` }}
              className="grid min-w-0 place-items-center overflow-hidden text-note whitespace-nowrap text-ink"
            >
              {spare > STEP && `${String(spare)} min to spare`}
            </span>
          )}
        </div>
        <div
          role="slider"
          tabIndex={0}
          aria-label="Minutes you have"
          aria-valuemin={LEAST}
          aria-valuemax={MOST}
          aria-valuenow={minutes}
          aria-valuetext={`${String(minutes)} minutes`}
          onPointerDown={(event) => {
            if (event.button !== 0) return;
            event.currentTarget.setPointerCapture(event.pointerId);
            off.current = minutes - at(event);
            setHeld(minutes);
          }}
          onPointerMove={(event) => {
            if (held === null) return;
            const now = within(at(event) + off.current);
            setHeld(now);
            change(Math.round(now / STEP) * STEP);
          }}
          // However it ends: let go, cancelled, or taken away by the browser.
          onLostPointerCapture={letGo}
          onKeyDown={(event) => {
            const to = {
              ArrowRight: minutes + STEP,
              ArrowUp: minutes + STEP,
              ArrowLeft: minutes - STEP,
              ArrowDown: minutes - STEP,
              Home: LEAST,
              End: MOST,
            }[event.key];
            if (to === undefined) return;
            event.preventDefault();
            change(within(to));
          }}
          className={cx(
            'absolute top-1/2 left-(--w) -ml-8 flex size-72 -translate-y-1/2 cursor-grab touch-none flex-col items-center justify-center rounded-pill border-6 border-bg bg-accent leading-none text-bg select-none active:cursor-grabbing',
            'motion-safe:transition-[scale,box-shadow] motion-safe:duration-150 hover:scale-110',
            // Held, it stays round and has a soft ring: the owner found a squeeze ugly.
            held !== null && 'scale-110 ring-8 ring-accent/28',
          )}
        >
          <span className="text-headline font-semibold">{minutes}</span>
          <span className="text-sm">min</span>
        </div>
      </div>
      <div className="flex flex-wrap items-center gap-8">
        <p role="status" className="mr-auto text-mute">
          {stuck
            ? 'Nothing else fits in its place.'
            : !next && (!book || read)
              ? 'That was your sitting.'
              : `${String(count)} ${count === 1 ? 'item' : 'items'}, ${String(total)} of ${String(minutes)} minutes${sat.more ? '' : '. That is everything you have.'}`}
        </p>
        {sat.more && (
          <Button size="md" className="rounded-pill!" onClick={sat.shuffle}>
            Shuffle
          </Button>
        )}
        {(next ?? (book && !read)) && (
          <Link
            to={next ? itemPlace(next.id) : bookPlace(book?.id ?? 0)}
            state={next ? undefined : { until: part?.to }}
            onClick={() => {
              if (next) sat.open(next.id);
              else sat.openBook();
            }}
            className={cx(buttonClass({ variant: 'primary' }), 'rounded-pill!')}
          >
            {items.some(opened) ? 'Open the next one' : 'Start reading'}
          </Link>
        )}
      </div>
    </section>
  );
}
