import { useEffect, useState, useSyncExternalStore, type RefObject } from 'react';
import type { Item } from '../api/client';
import { useNoteProgress } from './queries';

type Read = Pick<Item, 'minutes' | 'media' | 'progress'>;

/** How long a thing must be for its place to be kept: five minutes or more of reading. */
const LONG_MINUTES = 5;
/** Nearer the top or the end than this is not a place to come back to. */
const EDGE = 0.02;

/**
 * Whether the owner's place in an item is kept (owner's request, 2026-12-04): it is long enough
 * to be worth coming back to, and is read, not watched.
 */
export const tracked = (item: Read) => item.minutes >= LONG_MINUTES && item.media !== 'Video';

/**
 * Begun and not finished: it has a place to go on from. The last of most pages is notes and links,
 * so 95% is done, except where that leaves minutes of reading: in one of thirty or more (owner's
 * request, 2026-12-28).
 */
export const started = (item: Read) =>
  tracked(item) && item.progress > EDGE && item.progress < (item.minutes >= 30 ? 1 - EDGE : 0.95);

/** The minutes still to read, at the pace the whole was reckoned at. Never less than one. */
export const minutesLeft = (item: Read) =>
  Math.max(1, Math.ceil(item.minutes * (1 - item.progress)));

/** "1,670 words · 7 min": how long a thing is. */
export const lengthOf = (item: Pick<Item, 'words' | 'minutes'>) =>
  `${item.words.toLocaleString('en-US')} ${item.words === 1 ? 'word' : 'words'} · ${String(item.minutes)} min`;

/**
 * Where the owner is in the open item, from 0 to 1. It is heard only by the line and the words
 * that show it, so that following the scrolling draws those again and never the item's text:
 * drawn again at every step scrolled, a long discussion stops the page (found in the iPhone
 * app, 2026-12-04, where it froze for seconds).
 */
export interface Place {
  get: () => number;
  subscribe: (heard: () => void) => () => void;
}

function makePlace() {
  let at = 0;
  const hearing = new Set<() => void>();
  return {
    get: () => at,
    set(now: number) {
      at = now;
      for (const heard of hearing) heard();
    },
    subscribe(heard: () => void) {
      hearing.add(heard);
      return () => {
        hearing.delete(heard);
      };
    },
  };
}

/**
 * Follows how far down an open item the owner has read, and keeps it. A long item is opened
 * again where it was left, unless it is opened at something else (`resume` false: words a
 * search or a citation points at). What is given back is where to hear the place, or null for
 * an item whose place is not kept.
 */
export function useProgress(
  scroller: RefObject<HTMLElement | null>,
  item: (Read & { id: number }) | undefined,
  resume = true,
) {
  const { mutate } = useNoteProgress();
  const [place] = useState(makePlace);
  const id = item?.id;
  const kept = item ? tracked(item) : false;
  const from = item && started(item) ? item.progress : 0;

  useEffect(() => {
    const within = scroller.current;
    if (!within || id === undefined || !kept) return;
    const room = () => within.scrollHeight - within.clientHeight;
    let waiting: ReturnType<typeof setTimeout> | undefined;
    let last = from;
    let told = from;
    const tell = () => {
      waiting = undefined;
      // Not told again where it already is, as after being brought back to its place.
      if (Math.abs(last - told) < 0.005) return;
      told = last;
      mutate({ id, progress: Math.round(last * 1000) / 1000 });
    };
    const moved = () => {
      last = room() > 0 ? Math.min(1, Math.max(0, within.scrollTop / room())) : 0;
      place.set(last);
      // Told once the scrolling has paused, not for every line that goes by.
      clearTimeout(waiting);
      waiting = setTimeout(tell, 800);
    };
    // It starts at the top, whatever was open here before.
    place.set(0);
    within.addEventListener('scroll', moved, { passive: true });
    // Where it was left: it is in the item as it was when opened. Its pictures may still be
    // arriving, which moves where that place is, so it is found again as the text settles,
    // until the owner moves it themselves or a few seconds have passed.
    const settling = new ResizeObserver(() => {
      within.scrollTo({ top: from * room() });
    });
    const settled = () => {
      settling.disconnect();
    };
    const soon = setTimeout(settled, 3000);
    if (resume && from > 0) {
      within.scrollTo({ top: from * room() });
      for (const part of within.children) settling.observe(part);
      for (const own of ['wheel', 'touchstart', 'keydown', 'pointerdown']) {
        within.addEventListener(own, settled, { once: true, passive: true });
      }
    }
    return () => {
      settled();
      clearTimeout(soon);
      within.removeEventListener('scroll', moved);
      // Closed before the pause was over: the place is still told.
      if (waiting) {
        clearTimeout(waiting);
        tell();
      }
    };
    // Its place when opened is read once: later changes to it are this hook's own.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [id, kept, scroller, mutate, place]);

  return kept ? (place as Place) : null;
}

/** How far through the open item the owner is, as a line across the top of where it is read. */
export function ProgressLine({ place, className }: { place: Place; className?: string }) {
  const at = useSyncExternalStore(place.subscribe, place.get);
  return (
    <div
      role="progressbar"
      aria-label="Read so far"
      aria-valuemin={0}
      aria-valuemax={100}
      aria-valuenow={Math.round(at * 100)}
      className={className}
    >
      {/* Its length follows the reading, so it is computed, not a design value. */}
      <div className="h-2 bg-accent" style={{ width: `${String(at * 100)}%` }} />
    </div>
  );
}

/** Beside an open item's length, once it is begun: " · 3 min left", as the reading goes on. */
export function LeftNow({ place, item }: { place: Place; item: Read }) {
  const progress = useSyncExternalStore(place.subscribe, place.get);
  const now = { ...item, progress };
  return started(now) ? ` · ${String(minutesLeft(now))} min left` : null;
}

/** In a list: how much of a begun item is left, as a short bar and the minutes. */
export function Left({ item }: { item: Read }) {
  return (
    <span className="inline-flex shrink-0 items-center gap-8 text-meta font-normal whitespace-nowrap text-mute">
      <Bar progress={item.progress} />
      {minutesLeft(item)} min left
    </span>
  );
}

export const Bar = ({ progress }: { progress: number }) => (
  <span aria-hidden="true" className="block h-3 w-40 overflow-hidden rounded-2 bg-line">
    <span className="block h-full bg-accent" style={{ width: `${String(progress * 100)}%` }} />
  </span>
);
