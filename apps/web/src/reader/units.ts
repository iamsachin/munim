// An item's text as the runs that can be highlighted and searched, and what to mark in each.
import type { Fact, ItemDetail } from '../api/client';
import { findMatches, type Range } from './found';

export type Block = ItemDetail['blocks'][number];
export type Span = Extract<Block, { type: 'paragraph' }>['spans'][number];
export type Place = ItemDetail['highlights'][number];

/** Words an item is opened at, from a citation: which reply they are in (null for the item's own
 * text), and the words. */
export interface Cited {
  reply: number | null;
  quote: string;
}

/** What to mark in one unit: the owner's highlights, and what a search matched. */
export interface Marks {
  marked: Range[];
  found: Range[];
  /** What a model said of passages in it, when the owner asked if it is worth reading. */
  judged?: Judgement[];
  /** What was checked against the web in it, and where its words are now: whether this is the
   * first unit they are in, and the last. */
  checked?: { fact: Fact; range: Range; first: boolean; last: boolean }[];
  /** Marks that are more than a fill: drawn round the words, or with a note. */
  pencilled?: Drawn[];
}

/** A mark, and the characters of a unit it is on now. */
export interface Drawn {
  place: Place;
  range: Range;
  /** Whether it goes on after this piece of the text. */
  cut?: boolean;
}

/** Whether the owner wrote, typed or said something to it. */
export const isNoted = (place: Pick<Place, 'note' | 'ink'>) => Boolean(place.note || place.ink);

/** Puts a highlight on some characters of a unit. Its note is told of once, where it ends. */
function put(marks: Marks | undefined, place: Place, range: Range, last = true) {
  if (!marks) return;
  if (place.kind === 'highlight') marks.marked.push(range);
  // One in another colour is told by its place too, in each unit it is in.
  const tinted = place.kind === 'highlight' && place.colour !== 'amber';
  if (place.kind !== 'highlight' || tinted || (last && isNoted(place)))
    marks.pencilled = [
      ...(marks.pencilled ?? []),
      { place, range, ...(tinted && !last && { cut: true }) },
    ];
}

/**
 * What to mark in each unit of a part of a book, whose first is number `first`. A book's text
 * never changes, so a highlight is where it was made or nowhere.
 */
export function bookMarks(
  units: readonly string[],
  first: number,
  places: readonly Place[],
): Marks[] {
  const marks = units.map((): Marks => ({ marked: [], found: [] }));
  for (const place of places) {
    const last = place.end_unit ?? place.unit;
    for (let unit = Math.max(first, place.unit); unit <= last; unit++) {
      const text = units[unit - first];
      const range = text === undefined ? undefined : rangeIn(place, unit, text);
      if (range) put(marks[unit - first], place, range, unit === last);
    }
  }
  return marks;
}

/** What to mark in a text of one line: an answer's, or a part of a digest. Each highlight is
 * where it was made if those are still its words, or wherever its words now are. */
export function lineMarks(line: string, unit: number, places: readonly Place[]): Marks {
  const marks: Marks = { marked: [], found: [] };
  for (const place of places) {
    const range = rangeIn(place, unit, line);
    if (range) put(marks, place, range, unit === (place.end_unit ?? place.unit));
    else if (place.unit === unit && typeof place.end_unit !== 'number') {
      const at = line.indexOf(place.quote);
      if (at >= 0) put(marks, place, [at, at + place.quote.length]);
    }
  }
  return marks;
}

type Passage = Pick<Place, 'reply' | 'unit' | 'start' | 'end' | 'end_unit' | 'quote'>;

/** The characters of a unit that a passage has where it was made, if they are still its words.
 * One may run over several units: from a place in the first to a place in the last. */
export function rangeIn(place: Passage, unit: number, text: string): Range | undefined {
  const last = place.end_unit ?? place.unit;
  if (unit < place.unit || unit > last) return undefined;
  const range: Range = [
    unit === place.unit ? place.start : 0,
    unit === last ? place.end : text.length,
  ];
  const words = text.slice(...range);
  const same = last === place.unit ? words === place.quote : place.quote.includes(words);
  return same && words ? range : undefined;
}

/** Where a passage is now, a piece for each unit it is in: where it was made, or if the text
 * has changed since, wherever its words are. */
function locate(texts: readonly (readonly string[])[], place: Passage) {
  const part = place.reply === null ? 0 : place.reply + 1;
  const [first, last] = [place.unit, place.end_unit ?? place.unit];
  const units = texts[part]?.slice(first, last + 1) ?? [];
  const made = units.map((text, n) => rangeIn(place, first + n, text));
  if (made.length === last - first + 1 && made[0] && made.at(-1)) {
    return made.flatMap((range, n) => (range ? [{ part, unit: first + n, range }] : []));
  }
  const words = place.quote.toLowerCase();
  for (const [p, own] of texts.entries()) {
    const from = own.join('\n').toLowerCase().indexOf(words);
    if (from < 0) continue;
    let at = 0;
    return own.flatMap((text, unit) => {
      const range: Range = [
        Math.max(from - at, 0),
        Math.min(from + words.length - at, text.length),
      ];
      at += text.length + 1;
      return range[0] < range[1] ? [{ part: p, unit, range }] : [];
    });
  }
  return [];
}

export interface Judgement {
  range: Range;
  kind: 'good' | 'fluff' | 'selling' | 'low';
  why: string;
}

/** How many units a block is: a list is one per item and a table one per cell; code, images
 * and videos are none. */
export const unitCount = (block: Block) => runsOf(block).length;

/** A block's units: a list's items, a table's cells row by row, or its one run of text. */
const runsOf = (block: Block): (readonly Span[])[] =>
  block.type === 'list'
    ? block.items
    : block.type === 'table'
      ? block.rows.flat()
      : 'spans' in block
        ? [block.spans]
        : [];

/**
 * The units of some blocks, in reading order: each paragraph, heading, paragraph of a quotation,
 * list item and table cell is one. A highlight is stored as a unit's number and the characters
 * within it.
 */
export const unitsOf = (blocks: readonly Block[]): (readonly Span[])[] => blocks.flatMap(runsOf);

/**
 * What to mark, for every unit of every part of an item. The parts are its own text, then each
 * reply in turn.
 *
 * A highlight is marked where it was made if those characters are still its words. If the text
 * has changed since (a feed corrected an article, a discussion grew and the replies moved), it
 * is found again by its words, wherever they now are. What a search matched is marked in every
 * part, the replies too. Words the item was opened at (`cited`) are marked as a match is,
 * wherever they are.
 */
export function marksFor(
  parts: readonly (readonly Block[])[],
  highlights: readonly Place[],
  found: readonly (readonly string[])[],
  cited?: Cited,
  facts: readonly Fact[] = [],
): Marks[][] {
  const texts = parts.map((blocks) =>
    unitsOf(blocks).map((spans) => spans.map((span) => span.text).join('')),
  );
  const marks = texts.map((units) => units.map((): Marks => ({ marked: [], found: [] })));

  for (const place of highlights) {
    // A drawing on a picture is on no words.
    const at = place.kind === 'picture' ? [] : locate(texts, place);
    for (const [n, { part, unit, range }] of at.entries()) {
      put(marks[part]?.[unit], place, range, n === at.length - 1);
    }
  }
  for (const fact of facts) {
    const at = locate(texts, fact);
    for (const [n, { part, unit, range }] of at.entries()) {
      const on = marks[part]?.[unit];
      const said = { fact, range, first: n === 0, last: n === at.length - 1 };
      if (on) on.checked = [...(on.checked ?? []), said];
    }
  }

  // The search looks in the replies as well as the item's own text, so matches are looked for
  // in every part: all the units as one list, then each range given back to its own unit.
  const all = marks.flat();
  findMatches(texts.flat(), found).forEach((ranges, n) => {
    const unit = all[n];
    if (unit) unit.found = ranges;
  });

  if (cited) {
    const words = cited.quote.toLowerCase();
    // Looked for where they are said to be, then everywhere: replies move as a discussion grows.
    const first = cited.reply === null ? 0 : cited.reply + 1;
    look: for (const p of [first, ...texts.keys()]) {
      for (const [u, text] of (texts[p] ?? []).entries()) {
        const at = text.toLowerCase().indexOf(words);
        if (at < 0) continue;
        marks[p]?.[u]?.found.push([at, at + words.length]);
        break look;
      }
    }
  }
  return marks;
}

/**
 * Which highlight some marked words belong to: `at` is where they are in a unit's text. As
 * `marksFor` has it, one made just there comes first, then one found there by its words.
 */
export function highlightAt<T extends Place>(
  highlights: readonly T[],
  { reply, unit }: { reply: number | null; unit: number },
  text: string,
  [from, to]: Range,
): T | undefined {
  const over = ([start, end]: Range) => start < to && end > from;
  return (
    highlights.find((h) => {
      const range = h.reply === reply && rangeIn(h, unit, text);
      return range && over(range);
    }) ??
    highlights.find((h) => {
      const words = h.quote.toLowerCase();
      if (typeof h.end_unit === 'number') return words.includes(text.slice(from, to).toLowerCase());
      const start = text.toLowerCase().indexOf(words);
      return start >= 0 && over([start, start + words.length]);
    })
  );
}

/** Whether a highlight has every word typed: in its words, its note, its tags, or what it is
 * from. The iPhone's rule too (`hasWords` there). */
export function hasWords(
  h: { quote: string; note: string; title: string; origin: string; tags: readonly string[] },
  typed: string,
): boolean {
  const all = [h.quote, h.note, h.title, h.origin, ...h.tags].join('\n').toLowerCase();
  return typed
    .toLowerCase()
    .split(/\s+/)
    .every((word) => all.includes(word));
}

/** Whether a unit has anything drawn round its words. */
export const hasLines = (unit: Marks) =>
  unit.pencilled?.some(({ place }) => ['underline', 'circle', 'bar'].includes(place.kind)) ?? false;

/** Whether anything marked in the parts of an item, or drawn on its pictures, has a note. */
export const hasNotes = (parts: readonly (readonly Marks[])[], drawings: readonly Place[]) =>
  drawings.some(isNoted) ||
  parts.some((units) =>
    units.some((unit) => unit.pencilled?.some(({ place }) => isNoted(place)) ?? false),
  );

/** The part of each mark that falls inside [from, from + length), counted from `from`. */
export const drawnWithin = (drawn: readonly Drawn[], from: number, length: number): Drawn[] =>
  drawn.flatMap(({ place, range: [a, b], cut }) => {
    const range: Range = [Math.max(a, from) - from, Math.min(b, from + length) - from];
    return range[0] < range[1] ? [{ place, range, cut: cut || b > from + length }] : [];
  });

/** What a text whose units can be highlighted is in. */
export const TEXTS =
  '[data-highlight-item], [data-highlight-ask], [data-highlight-digest], [data-highlight-book]';
