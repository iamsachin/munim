import { expect, test } from 'vitest';
import { lengthOf, minutesLeft, started, tracked } from './progress';

const item = (minutes: number, progress = 0, media: 'Video' | 'Image' | null = null) => ({
  minutes,
  progress,
  media,
});

test('a long item keeps its place and says what is left', () => {
  expect(tracked(item(5))).toBe(true);
  expect(tracked(item(4))).toBe(false);
  // A video is watched, not read: its place is not kept, however long its description.
  expect(tracked(item(12, 0, 'Video'))).toBe(false);
  expect(started(item(8, 0.64))).toBe(true);
  // At the very top or the very end there is nowhere to go on from.
  expect(started(item(8, 0.01))).toBe(false);
  expect(started(item(8, 0.99))).toBe(false);
  expect(started(item(3, 0.5))).toBe(false);
  // The end of a short one is its notes and links; of a long one, minutes of reading.
  expect(started(item(8, 0.94))).toBe(true);
  expect(started(item(8, 0.95))).toBe(false);
  expect(started(item(29, 0.96))).toBe(false);
  expect(started(item(30, 0.96))).toBe(true);
  expect(started(item(30, 0.98))).toBe(false);
  expect(minutesLeft(item(8, 0.64))).toBe(3);
  expect(minutesLeft(item(7, 0))).toBe(7);
  expect(minutesLeft(item(5, 0.97))).toBe(1);
  expect(lengthOf({ words: 1670, minutes: 7 })).toBe('1,670 words · 7 min');
  expect(lengthOf({ words: 1, minutes: 1 })).toBe('1 word · 1 min');
});
