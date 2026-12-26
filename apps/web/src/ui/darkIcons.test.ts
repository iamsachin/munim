import { expect, test } from 'vitest';
import { lostInTheDark } from './darkIcons';

const pixels = (...some: [count: number, pixel: number[]][]) =>
  some.flatMap(([count, pixel]) => Array.from({ length: count }, () => pixel).flat());
const BLACK = [0, 0, 0, 255];
const WHITE = [255, 255, 255, 255];
const NOTHING = [0, 0, 0, 0];

test('a dark icon on nothing is lost; a light one, or one on a square of its own, is not', () => {
  expect(lostInTheDark(pixels([4, BLACK], [6, NOTHING]))).toBe(true);
  expect(lostInTheDark(pixels([4, WHITE], [6, NOTHING]))).toBe(false);
  expect(lostInTheDark(pixels([4, [255, 0, 0, 255]], [6, NOTHING]))).toBe(false);
  expect(lostInTheDark(pixels([9, BLACK], [1, WHITE]))).toBe(false);
  expect(lostInTheDark(pixels([10, NOTHING]))).toBe(false);
});
