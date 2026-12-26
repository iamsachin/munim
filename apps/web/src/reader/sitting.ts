import type { Item } from '../api/client';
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

export interface Sitting {
  minutes: number;
  /** What is in it, in the order it is read. */
  plan: number[];
  /** What was opened from it: it stays in its place, dimmed. */
  opened: number[];
  /** What was swapped or shuffled away. */
  passed: number[];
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

/** The first choices that fit in the time, one after another. */
export function fill(from: readonly Piece[], minutes: number, without: readonly number[] = []) {
  const plan: Piece[] = [];
  for (const item of from) {
    if (plan.length === MOST_ITEMS) break;
    if (!without.includes(item.id) && sum(plan) + takes(item) <= minutes) plan.push(item);
  }
  return ids(plan);
}

/** One item for the next choice that fits in its place. Null if nothing else does. */
export function swapped(from: readonly Piece[], now: Sitting, id: number): Sitting | null {
  const others = from.filter((item) => item.id !== id && now.plan.includes(item.id));
  const room = now.minutes - sum(others);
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

/** Another filling altogether. When little is left that was not seen, it starts over. */
export function shuffled(from: readonly Piece[], now: Sitting): Sitting {
  const passed = [...new Set([...now.passed, ...now.plan])];
  const time = (plan: readonly number[]) => sum(from.filter((item) => plan.includes(item.id)));
  const plan = fill(from, now.minutes, passed);
  if (time(plan) >= now.minutes * 0.6) return { ...now, plan, passed };
  // The first of what is there now is left out, so that it is not the same again.
  const again = fill(from, now.minutes, now.plan.slice(0, 1));
  return again.length > 0 ? { ...now, plan: again, passed: now.plan.slice(0, 1) } : now;
}
