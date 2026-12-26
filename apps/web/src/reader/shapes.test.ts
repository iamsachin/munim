import { expect, test } from 'vitest';
import { lanesOf, linesOf, neat, pathOf, pointsOf, type Box } from './shapes';

// The same cases as `ShapesTests` in the iPhone app's `LogicTests.swift`.
const box = (left: number, top: number, right: number, bottom: number): Box => ({
  left,
  top,
  right,
  bottom,
});

test('words on one line of text make one box; those on the next another', () => {
  expect(linesOf([box(0, 0, 40, 20), box(45, 2, 90, 20), box(0, 30, 50, 50)])).toEqual([
    box(0, 0, 90, 20),
    box(0, 30, 50, 50),
  ]);
});

test('one ring goes round lines under each other, and one round each part cut by a line end', () => {
  expect(neat('circle', [box(0, 0, 100, 20), box(0, 30, 90, 50)], 1)).toHaveLength(1);
  expect(neat('circle', [box(80, 0, 100, 20), box(0, 30, 20, 50)], 1)).toHaveLength(2);
});

test('a ring lies outside its words, and is the same each time', () => {
  const [ring = []] = neat('circle', [box(100, 100, 200, 120)], 7);
  expect(Math.min(...ring.map(([x]) => x))).toBeLessThan(100);
  expect(Math.max(...ring.map(([x]) => x))).toBeGreaterThan(200);
  expect(neat('circle', [box(100, 100, 200, 120)], 7)[0]).toEqual(ring);
});

test('an underline has a line under each line of words, and a bar one at their left', () => {
  const lines = [box(20, 0, 100, 20), box(20, 30, 90, 50)];
  expect(neat('underline', lines, 1)).toHaveLength(2);
  expect(neat('bar', lines, 1)).toEqual([
    [
      [8, 0],
      [6, 25],
      [8, 50],
    ],
  ]);
  expect(neat('highlight', lines, 1)).toEqual([]);
  expect(neat('underline', [], 1)).toEqual([]);
});

test('kept points become a rounded path', () => {
  expect(pathOf(pointsOf([0, 0, 1, 1, 2, 0]))).toBe('M0 0Q1 1 1.5 0.5L2 0');
  expect(pathOf([])).toBe('');
});

test('lines stand side by side only where their passages share a line of text', () => {
  const span = (top: number, bottom: number) => ({ top, bottom });
  expect(lanesOf([span(0, 20), span(0, 40), span(20, 40), undefined, span(38, 60)])).toEqual([
    0, 1, 0, 0, 0,
  ]);
});
