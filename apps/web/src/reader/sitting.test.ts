import { expect, test } from 'vitest';
import { choices, fill, shuffled, swapped, takes, timeOf, type Piece } from './sitting';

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
const sitting = (minutes: number, plan: number[]) => ({ minutes, plan, opened: [], passed: [] });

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
