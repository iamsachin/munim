import { useState } from 'react';
import type { BookSitting, Item } from '../api/client';
import { started } from './progress';
import {
  bookIn,
  fill,
  LEAST,
  MOST,
  shuffled,
  STEP,
  swapped,
  withoutBook,
  type BookPiece,
  type Sitting,
} from './sitting';

const KEY = 'munim.sitting';
const USUAL = 40;

const numbers = (value: unknown): value is number[] =>
  Array.isArray(value) && value.every((one) => Number.isInteger(one));

/** The book's part as it was kept, or none if it cannot be read. */
function piece(value: unknown): BookPiece | null {
  if (!value || typeof value !== 'object') return null;
  const { id, from, to, minutes, says, done } = value as Record<string, unknown>;
  return numbers([id, from, to, minutes]) && typeof says === 'string' && typeof done === 'boolean'
    ? ({ id, from, to, minutes, says, done } as BookPiece)
    : null;
}

/** What this browser kept of today's sitting. Of another day's only the time is used again. */
function kept(today: string): Sitting & { made: boolean } {
  const none = { minutes: USUAL, plan: [], opened: [], passed: [], book: null, out: false };
  try {
    const was: unknown = JSON.parse(localStorage.getItem(KEY) ?? 'null');
    if (!was || typeof was !== 'object') return { ...none, made: false };
    const { day, minutes, plan, opened, passed, book, out } = was as Record<string, unknown>;
    const whole =
      typeof minutes === 'number' && minutes % STEP === 0 && minutes >= LEAST && minutes <= MOST;
    const time = whole ? minutes : USUAL;
    return day === today && numbers(plan) && numbers(opened) && numbers(passed)
      ? { minutes: time, plan, opened, passed, book: piece(book), out: out === true, made: true }
      : { ...none, minutes: time, made: false };
  } catch {
    // Unreadable, or storage is off.
    return { ...none, made: false };
  }
}

/** Notes, from the open book, that the part of it in today's sitting was read to its end. */
export function bookDone(id: number, to: number) {
  try {
    const was = JSON.parse(localStorage.getItem(KEY) ?? 'null') as { book?: unknown } | null;
    const book = piece(was?.book);
    if (book?.id !== id || book.to !== to || book.done) return;
    localStorage.setItem(KEY, JSON.stringify({ ...was, book: { ...book, done: true } }));
  } catch {
    // Today then tells it by the place in the book.
  }
}

/**
 * Today's sitting, kept in this browser so that it is as it was left when the owner comes back
 * from an item. `from` is what it may be filled with, the first choice first, and null until
 * that is known; `offer` is what it may hold of a book. What comes in meanwhile never changes
 * it: nothing moves under the pointer.
 */
export function useSitting(from: readonly Item[] | null, offer: BookSitting | null, today: string) {
  const [held, setHeld] = useState<Sitting | null>(null);
  const keep = (next: Sitting) => {
    setHeld(next);
    try {
      localStorage.setItem(KEY, JSON.stringify({ ...next, day: today }));
    } catch {
      // It still holds until the page is left.
    }
  };

  let now = held;
  if (from && !now) {
    const { made, ...was } = kept(today);
    const there = made && (was.book !== null || from.some((item) => was.plan.includes(item.id)));
    if (there) now = was;
    else {
      const book = was.out ? null : bookIn(offer, was.minutes);
      now = { ...was, book, plan: fill(offered(from, was), was.minutes, [], book) };
    }
    setHeld(now);
  }
  if (!from || !now) return null;
  const sitting = now;
  const free = offered(from, sitting);

  return {
    minutes: sitting.minutes,
    book: sitting.book,
    /** Opened from here, or read elsewhere meanwhile. */
    opened: (item: Item) => sitting.opened.includes(item.id) || !waits(item),
    items: sitting.plan.flatMap((id) => from.find((item) => item.id === id) ?? []),
    /** Whether there is anything to put in it that is not there already. */
    more: free.some((item) => !sitting.plan.includes(item.id)),
    setMinutes(minutes: number) {
      // What was read of the book is not taken back.
      const book = sitting.book?.done || sitting.out ? sitting.book : bookIn(offer, minutes);
      keep({ ...sitting, minutes, book, plan: fill(free, minutes, sitting.passed, book) });
    },
    /** False if nothing else fits in its place. */
    swap(id: number) {
      // What was opened may be swapped too, so it counts for the room it takes.
      const known = from.filter((item) => free.includes(item) || sitting.plan.includes(item.id));
      const next = swapped(known, sitting, id);
      if (next) keep(next);
      return next !== null;
    },
    swapBook: () => {
      const known = from.filter((item) => free.includes(item) || sitting.plan.includes(item.id));
      keep(withoutBook(known, sitting));
    },
    shuffle: () => {
      keep(shuffled(free, sitting, bookIn(offer, sitting.minutes)));
    },
    /** Kept as it is, so that what is read of the book is known when the owner comes back. */
    openBook: () => {
      keep(sitting);
    },
    open(id: number) {
      if (!sitting.opened.includes(id)) keep({ ...sitting, opened: [...sitting.opened, id] });
    },
  };
}

export type Sat = NonNullable<ReturnType<typeof useSitting>>;

/** Still to be read, or begun and not finished. */
const waits = (item: Item) => item.unread || started(item);

/** What may still be put in: not what was read, nor what was opened from it already. */
const offered = (from: readonly Item[], sitting: Sitting) =>
  from.filter((item) => waits(item) && !sitting.opened.includes(item.id));
