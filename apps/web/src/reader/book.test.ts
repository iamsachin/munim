import { describe, expect, it } from 'vitest';
import type { BookBlock } from '../api/client';
import {
  chapterEnd,
  lettersBefore,
  pageAt,
  pagesIn,
  parseBookText,
  partOf,
  readingTime,
  unitsOf,
  within,
} from './book';

const span = (text: string) => ({ text, marks: [], href: null, to: null });
const blocks: BookBlock[] = [
  { type: 'heading', level: 2, spans: [span('One')] },
  { type: 'image', src: '/x', alt: '' },
  { type: 'paragraph', spans: [span('It '), span('began 😀.')] },
  { type: 'break' },
  { type: 'list', ordered: false, items: [[span('a')], [span('b')]] },
  { type: 'table', head: false, rows: [[[span('c')], []]] },
];
const parts = [
  { title: '', begins: false, first: 0, start: 0 },
  // A part of pictures alone, then the text after it, which has the same numbers.
  { title: 'One', begins: false, first: 2, start: 100 },
  { title: 'One', begins: true, first: 2, start: 100 },
  { title: 'One', begins: false, first: 9, start: 400 },
  { title: 'Two', begins: true, first: 12, start: 900 },
];
const part = { title: 'One', begins: true, first: 2, start: 100 };

describe('a book', () => {
  it('has pages by its letters, whatever the screen', () => {
    expect([pageAt(0), pageAt(1499), pageAt(1500)]).toEqual([1, 1, 2]);
    expect([pagesIn(0), pagesIn(1500), pagesIn(1501)]).toEqual([1, 1, 2]);
  });

  it('says how long is left', () => {
    expect(readingTime(10)).toBe('1 min');
    expect(readingTime(1311 * 60)).toBe('1 h');
    expect(readingTime(1311 * 111)).toBe('1 h 51 min');
  });

  it('counts units as the server does, and letters as the browser does', () => {
    const units = unitsOf(blocks);
    expect(units).toEqual(['One', 'It began 😀.', 'a', 'b', 'c', '']);
    expect(lettersBefore(units, part, { n: 2, char: 1 })).toBe(100 + 3 + 12 + 1);
  });

  it('finds the part a place is in, past one of pictures alone', () => {
    expect(partOf(parts, { at: 100 })).toBe(2);
    expect(partOf(parts, { at: 99 })).toBe(0);
    expect(partOf(parts, { unit: 2, char: 0 })).toBe(2);
    expect(partOf(parts, { unit: 11, char: 0 })).toBe(3);
    expect(partOf(parts, { at: 99_999 })).toBe(4);
  });

  it('ends a chapter where the next one begins, over a part that begins none', () => {
    expect(chapterEnd(parts, 2, 1000)).toBe(900);
    expect(chapterEnd(parts, 4, 1000)).toBe(1000);
  });

  it('finds a place in a part both ways, and stops at its end', () => {
    const units = unitsOf(blocks);
    expect(within(units, part, { at: 103 })).toEqual({ n: 1, char: 0 });
    expect(within(units, part, { at: 105 })).toEqual({ n: 1, char: 2 });
    expect(within(units, part, { at: 5000 })).toEqual({ n: 5, char: 0 });
    expect(within(units, part, { unit: 4, char: 1 })).toEqual({ n: 2, char: 1 });
    expect(within(units, part, { unit: 99, char: 0 }).n).toBe(5);
    expect(within([], part, { at: 100 })).toEqual({ n: 0, char: 0 });
  });

  it('keeps how the text is set, and nothing it does not know', () => {
    expect(parseBookText('{"face":"Sans","size":"Huge","ground":"Paper"}')).toMatchObject({
      face: 'Sans',
      size: 'Normal',
      ground: 'Paper',
      layout: 'Pages',
    });
    for (const bad of [null, '{', '[]', '3', '{"face":"toString"}']) {
      expect(parseBookText(bad).face).toBe('Serif');
    }
  });
});
