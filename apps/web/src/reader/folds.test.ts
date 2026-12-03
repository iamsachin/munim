import { expect, test } from 'vitest';
import { foldsOf, linesOf } from './folds';

const thread = (...replies: [depth: number, folded?: boolean][]) =>
  replies.map(([depth, folded = false]) => ({ depth, folded }));
const drawn = (folds: ReturnType<typeof foldsOf>) =>
  folds.map((f) => (f.hidden ? '.' : f.folded ? `+${String(f.hides)}` : 'o')).join(' ');

test('a folded reply hides itself and every reply under it, and nothing after', () => {
  const replies = thread([0, true], [1], [2], [0], [1, true], [1]);
  expect(drawn(foldsOf(replies))).toBe('+3 . . o +1 o');
});

test('a fold inside a folded reply is hidden with it', () => {
  expect(drawn(foldsOf(thread([0, true], [1, true], [2], [0])))).toBe('+3 . . o');
});

test('a reply that must be seen is drawn open, with those above it', () => {
  const replies = thread([0, true], [1, true], [2], [1], [0, true]);
  // The third reply is where a search matched: its two parents open, its folded sibling's
  // subtree and the last reply stay as they were.
  expect(drawn(foldsOf(replies, new Set([2])))).toBe('o o o o +1');
});

test('each reply has the lines of the replies it is under, then its own', () => {
  expect(linesOf(thread([0], [1], [2], [1], [0]))).toEqual([[0], [0, 1], [0, 1, 2], [0, 3], [4]]);
});

test('a reply past the deepest level lines up there, and a skipped level is its own', () => {
  const deep = linesOf(thread([0], [1], [2], [3], [4], [5], [6], [7]));
  expect(deep[7]).toEqual([0, 1, 2, 3, 4, 5, 7]);
  expect(linesOf(thread([0], [2]))[1]).toEqual([0, 1, 1]);
});
