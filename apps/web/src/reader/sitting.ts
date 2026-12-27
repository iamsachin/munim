import type { BookSitting, Item } from '../api/client';
import { pageAt } from './book';
import { minutesLeft, started } from './progress';

/*
 * A sitting: what fits in the time the owner says they have. It is reckoned from what the app
 * already holds, with no model. The iPhone and iPad follow the same rule, with the same cases
 * (`Sitting.swift`).
 */

/** The time that can be asked for, and the step it moves in. */
export const LEAST = 5;
export const MOST = 60;
export const STEP = 5;
/** More than this and each is too thin to be seen. */
const MOST_ITEMS = 6;
/** So many replies and it is among the day's big discussions. */
const BUSY = 100;

export type Piece = Pick<
  Item,
  'id' | 'minutes' | 'media' | 'progress' | 'sub' | 'replies' | 'picture' | 'later_at'
>;

/**
 * The part of a book in a sitting: from one place to another, in letters of the book. The server
 * says how far each length of sitting goes (`books.stops`). On the web only, so far.
 */
export interface BookPiece {
  id: number;
  from: number;
  to: number;
  minutes: number;
  /** Where it goes to: "To page 12". */
  says: string;
  /** Read to its end. */
  done: boolean;
}

export interface Sitting {
  minutes: number;
  /** What is in it, in the order it is read. */
  plan: number[];
  /** What was opened from it: it stays in its place, dimmed. */
  opened: number[];
  /** What was swapped or shuffled away. */
  passed: number[];
  /** The book, which is last in it. */
  book: BookPiece | null;
  /** Whether the book was swapped away. It stays out until a shuffle starts over. */
  out: boolean;
}

/** A video that is live or has yet to begin: it has no length, so it cannot be planned for. */
export const onAir = (item: Pick<Item, 'media' | 'sub'>) =>
  item.media === 'Video' && (item.sub === 'live now' || item.sub === 'upcoming');

/** How long an item takes from here: a video by its own length, what is begun by what is left. */
export function takes(item: Piece): number {
  // "video 18:24" or "video 1:02:33". Its `minutes` are those of its description.
  const clock = item.media === 'Video' ? /\d+(?::\d\d)+$/.exec(item.sub)?.[0] : undefined;
  if (clock) {
    const seconds = clock.split(':').reduce((sum, part) => sum * 60 + Number(part), 0);
    return Math.max(1, Math.ceil(seconds / 60));
  }
  return started(item) ? minutesLeft(item) : Math.max(1, item.minutes);
}

/** That, in words: "12 min", or what a video with no length yet is. */
export function timeOf(item: Piece): string {
  if (onAir(item)) return item.sub === 'upcoming' ? 'Upcoming' : 'Live now';
  return `${String(takes(item))} min`;
}

function rank(item: Piece, fresh: ReadonlySet<number>): number {
  if (started(item)) return 0;
  if (fresh.has(item.id) && item.replies >= BUSY) return 1;
  if (fresh.has(item.id) && item.picture) return 2;
  return item.later_at ? 3 : 4;
}

/**
 * What a sitting may be filled with, the first choice first: what is begun, the nearest to its
 * end first; the day's big discussions, the busiest first; what is new and has a picture; what
 * waits in Read later; the rest. Never a video that is live or yet to begin. Among the last three the longest leads, so that a few good
 * pieces fill the time and not many scraps.
 */
export function choices<T extends Piece>(lists: {
  begun: readonly T[];
  fresh: readonly T[];
  later: readonly T[];
}): T[] {
  const fresh = new Set(lists.fresh.map((item) => item.id));
  const each = new Map([...lists.begun, ...lists.fresh, ...lists.later].map((i) => [i.id, i]));
  return [...each.values()]
    .filter((item) => !onAir(item))
    .sort((a, b) => {
      const by = rank(a, fresh) - rank(b, fresh);
      if (by) return by;
      if (started(a)) return takes(a) - takes(b);
      if (rank(a, fresh) === 1) return b.replies - a.replies;
      return takes(b) - takes(a);
    });
}

const ids = (items: readonly Piece[]) => items.map((item) => item.id);
const sum = (items: readonly Piece[]) => items.reduce((n, item) => n + takes(item), 0);

/** The first choices that fit in the time beside the book, one after another. */
export function fill(
  from: readonly Piece[],
  minutes: number,
  without: readonly number[] = [],
  book: BookPiece | null = null,
) {
  const room = minutes - (book?.minutes ?? 0);
  const plan: Piece[] = [];
  for (const item of from) {
    if (plan.length === MOST_ITEMS - (book ? 1 : 0)) break;
    if (!without.includes(item.id) && sum(plan) + takes(item) <= room) plan.push(item);
  }
  return ids(plan);
}

/** The part of the book a sitting this long holds: none in a short one. */
export function bookIn(offer: BookSitting | null, minutes: number): BookPiece | null {
  const stop = offer?.stops.find((one) => one.sitting === minutes);
  if (!offer || !stop) return null;
  const says = {
    book: 'To the end of the book',
    chapter: `To the end of ${stop.chapter || 'the chapter'}`,
    page: `To page ${String(pageAt(Math.max(0, stop.to - 1)))}`,
  }[stop.ends];
  return {
    ...{ id: offer.id, from: offer.at, to: stop.to, minutes: stop.minutes },
    says,
    done: false,
  };
}

/** The sitting without the book, with the next choices that fit in its place. */
export function withoutBook(from: readonly Piece[], now: Sitting): Sitting {
  const known = from.filter((item) => now.plan.includes(item.id));
  const more = fill(from, now.minutes - sum(known), [...now.plan, ...now.passed]);
  const plan = [...now.plan, ...more].slice(0, MOST_ITEMS);
  return { ...now, plan, book: null, out: true };
}

/** One item for the next choice that fits in its place. Null if nothing else does. */
export function swapped(from: readonly Piece[], now: Sitting, id: number): Sitting | null {
  const others = from.filter((item) => item.id !== id && now.plan.includes(item.id));
  const room = now.minutes - sum(others) - (now.book?.minutes ?? 0);
  const fits = (item: Piece) => !now.plan.includes(item.id) && takes(item) <= room;
  // What was passed over comes round again once there is nothing new to offer.
  const unseen = from.find((item) => fits(item) && !now.passed.includes(item.id));
  const next = unseen ?? from.find(fits);
  if (!next) return null;
  return {
    ...now,
    plan: now.plan.map((one) => (one === id ? next.id : one)),
    passed: unseen ? [...now.passed, id] : [id],
  };
}

/**
 * Another filling altogether, beside the same part of the book. When little is left that was not
 * seen, it starts over, and `book` comes back if it was swapped away.
 */
export function shuffled(
  from: readonly Piece[],
  now: Sitting,
  book: BookPiece | null = null,
): Sitting {
  const passed = [...new Set([...now.passed, ...now.plan])];
  const time = (plan: readonly number[]) =>
    sum(from.filter((item) => plan.includes(item.id))) + (now.book?.minutes ?? 0);
  const plan = fill(from, now.minutes, passed, now.book);
  if (plan.length > 0 && time(plan) >= now.minutes * 0.6) return { ...now, plan, passed };
  // The first of what is there now is left out, so that it is not the same again.
  const back = now.book ?? book;
  const again = fill(from, now.minutes, now.plan.slice(0, 1), back);
  if (again.length === 0 && back === now.book) return now;
  return { ...now, plan: again, passed: now.plan.slice(0, 1), book: back, out: false };
}
