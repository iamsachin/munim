// What an open book is reckoned by: its pages, the time left in it, and where a place is. The
// server counts the same letters (`reader/books.py`), in UTF-16 units.
import type { BookBlock, BookDetail } from '../api/client';
import { FACES, SIZES, SPACINGS } from '../theme';

/** Letters to a page. A page's number is told from the text, not from the screen, so it is the
 * same on every device and at every size of text. */
const PAGE = 1500;
/** 230 words a minute, as for articles, of 5.7 letters with their spaces. */
const MINUTE = 1311;

export const pageAt = (at: number) => Math.floor(at / PAGE) + 1;
export const pagesIn = (letters: number) => Math.max(1, Math.ceil(letters / PAGE));

/** How long so many letters take, in words: "8 min", "1 h 51 min". */
export function readingTime(letters: number): string {
  const minutes = Math.max(1, Math.round(letters / MINUTE));
  if (minutes < 60) return `${String(minutes)} min`;
  const rest = minutes % 60;
  return `${String(Math.floor(minutes / 60))} h${rest ? ` ${String(rest)} min` : ''}`;
}

export const percent = (at: number, letters: number) =>
  `${String(Math.round((at / Math.max(1, letters)) * 100))}%`;

/** Its series, with its number there if it has one: "The Slow Hours, 2". */
export const seriesOf = (book: { series: string; series_number: string }) =>
  [book.series, book.series_number].filter(Boolean).join(', ');

type Parts = BookDetail['parts'];

/** A place in the text: by the letters before it, or by its unit. */
export type Spot = { at: number } | { unit: number; char: number };
/** Where to go in a part: to a place, or so many pages from its start or its end. */
export type Target = Spot | { page: number } | { back: number };

/** The part a place is in. One of pictures alone has the number of the part after it, so the
 * last that begins there is meant. */
export function partOf(parts: Parts, target: Spot): number {
  const from = 'at' in target ? 'start' : 'first';
  const to = 'at' in target ? target.at : target.unit;
  return Math.max(
    0,
    parts.findLastIndex((part) => part[from] <= to),
  );
}

/** Where the chapter that a part is in ends: where the next begins, or the book ends. */
export const chapterEnd = (parts: Parts, n: number, letters: number) =>
  parts.slice(n + 1).find((part) => part.begins)?.start ?? letters;

/** The units of a part: the text of each paragraph, list item and cell, as a highlight counts. */
export const unitsOf = (blocks: readonly BookBlock[]): string[] =>
  blocks
    .flatMap((block) =>
      block.type === 'list'
        ? block.items
        : block.type === 'table'
          ? block.rows.flat()
          : 'spans' in block
            ? [block.spans]
            : [],
    )
    .map((spans) => spans.map((span) => span.text).join(''));

/** The unit within a part, and the character in it, that a place is at. */
export function within(
  units: readonly string[],
  part: Parts[number],
  target: Spot,
): { n: number; char: number } {
  const last = Math.max(0, units.length - 1);
  if ('unit' in target) {
    const n = Math.min(last, Math.max(0, target.unit - part.first));
    return { n, char: target.char };
  }
  let rest = target.at - part.start;
  for (const [n, text] of units.entries()) {
    if (rest < text.length) return { n, char: Math.max(0, rest) };
    rest -= text.length;
  }
  return { n: last, char: units[last]?.length ?? 0 };
}

/** The letters of the book before a place in a part. */
export const lettersBefore = (
  units: readonly string[],
  part: Parts[number],
  { n, char }: { n: number; char: number },
) => part.start + units.slice(0, n).reduce((sum, text) => sum + text.length, 0) + char;

/*
 * How a book's text is set. It is apart from an article's: a novel is read in another way. Kept
 * in this browser.
 */
export const BOOK_WIDTHS = { Narrow: 400, Normal: 480, Wide: 580 } as const;
export const GROUNDS = { 'As the app': undefined, Paper: 'paper', Black: 'black' } as const;
export const LAYOUTS = { Pages: true, Scrolling: false } as const;

export interface BookText {
  layout: keyof typeof LAYOUTS;
  face: keyof typeof FACES;
  size: keyof typeof SIZES;
  spacing: keyof typeof SPACINGS;
  width: keyof typeof BOOK_WIDTHS;
  ground: keyof typeof GROUNDS;
}

const DEFAULTS: BookText = {
  layout: 'Pages',
  face: 'Serif',
  size: 'Normal',
  spacing: 'Normal',
  width: 'Normal',
  ground: 'As the app',
};
const TABLES = {
  layout: LAYOUTS,
  face: FACES,
  size: SIZES,
  spacing: SPACINGS,
  width: BOOK_WIDTHS,
  ground: GROUNDS,
};

/** What this browser kept, with anything it does not know left at the default. */
export function parseBookText(raw: string | null): BookText {
  let kept: unknown;
  try {
    kept = JSON.parse(raw ?? 'null');
  } catch {
    kept = null;
  }
  const was = (typeof kept === 'object' && kept !== null ? kept : {}) as Record<string, unknown>;
  const known = Object.entries(TABLES).filter(([key, table]) => {
    const value = was[key];
    return typeof value === 'string' && Object.hasOwn(table, value);
  });
  return { ...DEFAULTS, ...Object.fromEntries(known.map(([key]) => [key, was[key]])) };
}
