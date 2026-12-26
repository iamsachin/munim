import { useState } from 'react';
import type { Item } from '../api/client';
import { started } from './progress';
import { fill, LEAST, MOST, shuffled, STEP, swapped, type Sitting } from './sitting';

const KEY = 'munim.sitting';
const USUAL = 40;

const numbers = (value: unknown): value is number[] =>
  Array.isArray(value) && value.every((one) => Number.isInteger(one));

/** What this browser kept of today's sitting. Of another day's only the time is used again. */
function kept(today: string): Sitting {
  const none = { minutes: USUAL, plan: [], opened: [], passed: [] };
  try {
    const was: unknown = JSON.parse(localStorage.getItem(KEY) ?? 'null');
    if (!was || typeof was !== 'object') return none;
    const { day, minutes, plan, opened, passed } = was as Record<string, unknown>;
    const whole =
      typeof minutes === 'number' && minutes % STEP === 0 && minutes >= LEAST && minutes <= MOST;
    const time = whole ? minutes : USUAL;
    return day === today && numbers(plan) && numbers(opened) && numbers(passed)
      ? { minutes: time, plan, opened, passed }
      : { ...none, minutes: time };
  } catch {
    // Unreadable, or storage is off.
    return none;
  }
}

/**
 * Today's sitting, kept in this browser so that it is as it was left when the owner comes back
 * from an item. `from` is what it may be filled with, the first choice first, and null until
 * that is known. What comes in meanwhile never changes it: nothing moves under the pointer.
 */
export function useSitting(from: readonly Item[] | null, today: string) {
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
    const was = kept(today);
    const there = from.some((item) => was.plan.includes(item.id));
    now = there ? was : { ...was, plan: fill(offered(from, was), was.minutes) };
    setHeld(now);
  }
  if (!from || !now) return null;
  const sitting = now;
  const offer = offered(from, sitting);

  return {
    minutes: sitting.minutes,
    /** Opened from here, or read elsewhere meanwhile. */
    opened: (item: Item) => sitting.opened.includes(item.id) || !waits(item),
    items: sitting.plan.flatMap((id) => from.find((item) => item.id === id) ?? []),
    /** Whether there is anything to put in it that is not there already. */
    more: offer.some((item) => !sitting.plan.includes(item.id)),
    setMinutes(minutes: number) {
      keep({ ...sitting, minutes, plan: fill(offer, minutes, sitting.passed) });
    },
    /** False if nothing else fits in its place. */
    swap(id: number) {
      // What was opened may be swapped too, so it counts for the room it takes.
      const known = from.filter((item) => offer.includes(item) || sitting.plan.includes(item.id));
      const next = swapped(known, sitting, id);
      if (next) keep(next);
      return next !== null;
    },
    shuffle: () => {
      keep(shuffled(offer, sitting));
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
