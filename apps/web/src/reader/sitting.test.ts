import { expect, test } from 'vitest';
import {
  bookIn,
  choices,
  fill,
  shuffled,
  swapped,
  takes,
  timeOf,
  withoutBook,
  type BookPiece,
  type Piece,
  type Sitting,
} from './sitting';

const piece = (id: number, minutes: number, more: Partial<Piece> = {}): Piece => ({
  id,
  minutes,
  media: null,
  progress: 0,
  sub: '',
  replies: 0,
  picture: null,
  later_at: null,
  ...more,
});

// The same cases as the iPhone's (`LogicTests.swift`).
const begun = [piece(1, 14, { progress: 0.3 }), piece(2, 11, { progress: 0.75 })];
const fresh = [
  piece(3, 14, { replies: 388 }),
  piece(4, 3, { media: 'Video', sub: 'video 12:07', picture: '/4' }),
  piece(5, 8, { picture: '/5' }),
  piece(6, 6),
];
const later = [piece(7, 9, { later_at: '2026-12-01T08:00:00Z' })];
const all = choices({ begun, fresh, later });
const sitting = (minutes: number, plan: number[], book: BookPiece | null = null): Sitting => ({
  ...{ minutes, plan, book },
  ...{ opened: [], passed: [], out: false },
});

test('an item takes its own time: a video its length, what is begun what is left', () => {
  expect(takes(piece(1, 3, { media: 'Video', sub: 'video 18:24' }))).toBe(19);
  expect(takes(piece(1, 3, { media: 'Video', sub: 'video 1:02:33' }))).toBe(63);
  expect(takes(piece(1, 3, { media: 'Video', sub: 'video' }))).toBe(3);
  expect(takes(piece(1, 11, { progress: 0.75 }))).toBe(3);
  expect(takes(piece(1, 0))).toBe(1);
});

test('what is begun comes first, then the busiest, then pictures, then what waits', () => {
  expect(all.map((item) => item.id)).toEqual([2, 1, 3, 4, 5, 7, 6]);
  // In two lists at once it is still one item.
  expect(choices({ begun, fresh: [...fresh, ...begun], later: begun })).toHaveLength(6);
});

test('a video with no length yet is never in a sitting, and says what it is', () => {
  const live = piece(8, 9, { media: 'Video', sub: 'live now', replies: 500, picture: '/8' });
  const soon = piece(9, 9, { media: 'Video', sub: 'upcoming', later_at: '2026-12-01T08:00:00Z' });
  expect(choices({ begun: [], fresh: [live], later: [soon] })).toEqual([]);
  expect([live, soon].map(timeOf)).toEqual(['Live now', 'Upcoming']);
  expect(timeOf(piece(4, 3, { media: 'Video', sub: 'video 55:21' }))).toBe('56 min');
});

test('the time is filled and never passed', () => {
  expect(fill(all, 40)).toEqual([2, 1, 3, 4]);
  expect(fill(all, 25)).toEqual([2, 1, 5]);
  expect(fill(all, 5)).toEqual([2]);
  expect(fill([piece(9, 30)], 10)).toEqual([]);
  expect(fill([], 40)).toEqual([]);
  const scraps = Array.from({ length: 9 }, (_, i) => piece(i, 1));
  expect(fill(scraps, 60)).toHaveLength(6);
});

test('a swap puts the next that fits in the same place, and says when nothing does', () => {
  const now = sitting(40, [2, 1, 3, 4]);
  const next = swapped(all, now, 3);
  expect(next?.plan).toEqual([2, 1, 5, 4]);
  expect(next?.passed).toEqual([3]);
  expect(swapped(all, sitting(5, [2]), 2)).toBeNull();
});

test('a shuffle brings others, and starts over when there are none', () => {
  const once = shuffled(all, sitting(25, [2, 1, 5]));
  expect(once.plan).toEqual([3, 7]);
  const twice = shuffled(all, once);
  expect(twice.plan).not.toEqual(once.plan);
  expect(twice.plan.length).toBeGreaterThan(0);
  expect(shuffled([], sitting(25, [])).plan).toEqual([]);
});

// On the web only, until the apps have books.
const stop = (sitting: number, minutes: number, ends: 'book' | 'chapter' | 'page') => ({
  ...{ sitting, minutes, ends, to: 3000, chapter: ends === 'chapter' ? 'The hall' : '' },
});
const offer = { id: 9, at: 100, stops: [stop(10, 5, 'page'), stop(25, 12, 'chapter')] };

test('a book has the part its length of sitting allows, and none in a short one', () => {
  expect(bookIn(offer, 5)).toBeNull();
  expect(bookIn(null, 40)).toBeNull();
  expect(bookIn(offer, 25)).toEqual({
    ...{ id: 9, from: 100, to: 3000, minutes: 12, says: 'To the end of The hall', done: false },
  });
  // The page the part ends on, not the one that begins there.
  expect(bookIn(offer, 10)?.says).toBe('To page 2');
});

test('what else is in the sitting fits beside the book', () => {
  const book = bookIn(offer, 25);
  expect(fill(all, 25, [], book)).toEqual([2, 1]);
  const scraps = Array.from({ length: 9 }, (_, i) => piece(i, 1));
  expect(fill(scraps, 60, [], book)).toHaveLength(5);
  // 14 minutes do not fit in the place of 10: the book has the rest.
  expect(swapped(all, sitting(25, [2, 1], book), 1)?.plan).toEqual([2, 5]);
});

test('the book swapped away stays out until the shuffle starts over', () => {
  const book = bookIn(offer, 25);
  const without = withoutBook(all, sitting(25, [2, 1], book));
  expect(without).toMatchObject({ plan: [2, 1, 5], book: null, out: true });
  const once = shuffled(all, without, book);
  expect(once).toMatchObject({ plan: [3, 7], book: null, out: true });
  const twice = shuffled(all, once, book);
  expect(twice).toMatchObject({ plan: [4, 6], book: null, out: true });
  expect(shuffled(all, twice, book)).toMatchObject({ book, out: false });
  // With nothing else to read, it comes back by itself.
  expect(shuffled([], sitting(25, []), book)).toMatchObject({ plan: [], book });
});
