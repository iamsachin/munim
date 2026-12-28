import { describe, expect, it, test } from 'vitest';
import {
  bookMarks,
  hasWords,
  highlightAt,
  marksFor,
  unitCount,
  unitsOf,
  type Block,
  type Place,
} from './units';

const span = (text: string, marks: ('bold' | 'italic' | 'code')[] = []) => ({
  text,
  marks,
  href: null,
});
const paragraph = (...texts: string[]): Block => ({
  type: 'paragraph',
  spans: texts.map((text, i) => span(text, i % 2 ? ['bold'] : [])),
});
const place = (unit: number, start: number, quote: string, reply: number | null = null): Place => ({
  id: 1,
  reply,
  unit,
  start,
  end: start + quote.length,
  quote,
  kind: 'highlight',
  strokes: [],
  note: '',
  how: 'typed',
  colour: 'amber',
});

const ARTICLE: Block[] = [
  paragraph('Incremental sync is ', 'fast', ' until it is wrong.'),
  { type: 'code', text: 'sync --full', lang: '', parts: [] },
  { type: 'list', ordered: false, items: [[span('Check weekly')], [span('Keep a log')]] },
  { type: 'image', src: '/x', alt: '' },
  { type: 'quote', spans: [span('Wrong silently.')] },
];

test('each paragraph, list item and quotation is a unit; code and images are none', () => {
  expect(unitsOf(ARTICLE).map((spans) => spans.map((s) => s.text).join(''))).toEqual([
    'Incremental sync is fast until it is wrong.',
    'Check weekly',
    'Keep a log',
    'Wrong silently.',
  ]);
});

test("a table's cells are units, row by row, between what stands round it", () => {
  const table: Block = {
    type: 'table',
    head: true,
    rows: [
      [[span('Round')], [span('Time')]],
      [[span('1')], []],
    ],
  };
  const blocks: Block[] = [
    { type: 'paragraph', spans: [span('Before')] },
    table,
    { type: 'paragraph', spans: [span('After')] },
  ];
  expect(unitsOf(blocks).map((spans) => spans.map((s) => s.text).join(''))).toEqual([
    'Before',
    'Round',
    'Time',
    '1',
    '',
    'After',
  ]);
  expect(unitCount(table)).toBe(4);
});

test('a highlight is marked where it was made, even across bold text', () => {
  // "is fast until" starts in plain text, crosses the bold word and ends in plain text.
  const [text] = marksFor([ARTICLE], [place(0, 17, 'is fast until'), place(2, 0, 'Keep')], []);
  expect(text?.map((unit) => unit.marked)).toEqual([[[17, 30]], [], [[0, 4]], []]);
});

test('if the text has changed, a highlight is found again by its words, in any case', () => {
  const stale = place(0, 3, 'WRONG SILENTLY');
  const [text] = marksFor([ARTICLE], [stale], []);
  expect(text?.map((unit) => unit.marked)).toEqual([[], [], [], [[0, 14]]]);
  // Words that are no longer anywhere are simply not marked.
  expect(
    marksFor([ARTICLE], [place(0, 0, 'gone entirely')], [])
      .flat()
      .flatMap((u) => u.marked),
  ).toEqual([]);
});

test('a highlight in a reply is marked in that reply, or wherever its words went', () => {
  const replies = [[paragraph('Agreed.')], [paragraph('Export first is right.')]];
  const marks = marksFor([ARTICLE, ...replies], [place(0, 0, 'Export first', 1)], []);
  expect(marks[2]?.[0]?.marked).toEqual([[0, 12]]);
  // The discussion grew and the reply is now the first one: it is found by its words.
  const moved = marksFor([ARTICLE, replies[1] ?? []], [place(0, 0, 'Export first', 1)], []);
  expect(moved[1]?.[0]?.marked).toEqual([[0, 12]]);
});

test('search matches are found across bold text, in the item and in its replies', () => {
  const found = [['sync'], ['is'], ['fast']];
  const marks = marksFor([ARTICLE, [paragraph('Agreed.')], [paragraph('sync is fast')]], [], found);
  expect(marks[0]?.[0]?.found).toEqual([[12, 24]]);
  expect(marks[1]?.[0]?.found).toEqual([]);
  expect(marks[2]?.[0]?.found).toEqual([[0, 12]]);
  // Words only a reply has are marked there.
  const reply = marksFor([ARTICLE, [paragraph('Keep a ledger.')]], [], [['ledger']]);
  expect(reply[0]?.every((unit) => unit.found.length === 0)).toBe(true);
  expect(reply[1]?.[0]?.found).toEqual([[7, 13]]);
});

test('words an item was opened at are marked as a match, where they are said to be or wherever they went', () => {
  const replies = [[paragraph('Agreed.')], [paragraph('Export ', 'first', ' is right.')]];
  // In a reply, whatever their case, across bold text.
  const marks = marksFor([ARTICLE, ...replies], [], [], { reply: 1, quote: 'export first is' });
  expect(marks[2]?.[0]?.found).toEqual([[0, 15]]);
  expect(marks.flat().filter((unit) => unit.found.length)).toHaveLength(1);
  // The reply has moved: the words are found where they now are. In the item's own text too.
  const moved = marksFor([ARTICLE, replies[1] ?? []], [], [], { reply: 4, quote: 'first is' });
  expect(moved[1]?.[0]?.found).toEqual([[7, 15]]);
  const own = marksFor([ARTICLE, ...replies], [], [], { reply: null, quote: 'Keep a log' });
  expect(own[0]?.[2]?.found).toEqual([[0, 10]]);
  // Words that are nowhere mark nothing.
  const none = marksFor([ARTICLE], [], [], { reply: null, quote: 'cheese' });
  expect(none.flat().every((unit) => unit.found.length === 0)).toBe(true);
});

test('a pressed highlight is the one made there, or the one its words are found by', () => {
  const made = { ...place(1, 4, 'sync is fast', 2), id: 1 };
  const moved = { ...place(9, 0, 'is fast until'), id: 2 };
  const text = 'The sync is fast until it is not.';
  const at = { reply: 2, unit: 1 };
  expect(highlightAt([moved, made], at, text, [4, 16])?.id).toBe(1);
  expect(highlightAt([moved, made], at, text, [17, 22])?.id).toBe(2);
  expect(highlightAt([moved, made], at, text, [30, 32])).toBeUndefined();
});

test('highlights are searched by their words, note, tags and what they are from', () => {
  const h = {
    quote: 'Backups you have not restored are wishes.',
    note: 'Test ours in January',
    title: 'Running your own server',
    origin: 'Small Web',
    tags: ['ops'],
  };
  for (const typed of ['', '  ', 'WISHES', 'january', 'own server', 'ops backups', 'small']) {
    expect(hasWords(h, typed), typed).toBe(true);
  }
  expect(hasWords(h, 'ops cheese')).toBe(false);
});

test('what was checked is found by its words when they have moved', () => {
  const fact = {
    ...{
      id: 7,
      reply: 0,
      unit: 4,
      start: 0,
      end: 6,
      quote: 'Agreed',
      kind: 'fact' as const,
      level: 0,
      terms: [],
      status: 'done' as const,
    },
    ...{ verdict: 'partly' as const, says: 'Partly right', why: '', sources: [] },
    ...{ problem: '', needs: '' as const },
  };
  const marks = marksFor([ARTICLE, [paragraph('Yes. Agreed.')]], [], [], undefined, [fact]);
  expect(marks[1]?.[0]?.checked).toEqual([{ fact, range: [5, 11], first: true, last: true }]);
});

// The iPhone has the same cases (`LogicTests.swift`).
test('a highlight over several units has a piece in each, and is found again as one', () => {
  const over = { ...place(1, 6, 'weekly\nKeep a log\nWrong'), end_unit: 3, end: 5, note: 'Yes' };
  const [marks] = marksFor([ARTICLE], [over], []);
  expect(marks?.map((unit) => unit.marked)).toEqual([[], [[6, 12]], [[0, 10]], [[0, 5]]]);
  // Its note is told of once, where it ends.
  expect(marks?.map((unit) => unit.pencilled?.length ?? 0)).toEqual([0, 0, 0, 1]);
  const [moved] = marksFor([ARTICLE], [{ ...over, unit: 0, end_unit: 2 }], []);
  expect(moved?.map((unit) => unit.marked)).toEqual([[], [[6, 12]], [[0, 10]], [[0, 5]]]);
  expect(highlightAt([over], { reply: null, unit: 2 }, 'Keep a log', [0, 10])).toBe(over);
  expect(highlightAt([over], { reply: null, unit: 1 }, 'Check weekly', [0, 5])).toBeUndefined();
});

describe('highlights in a book', () => {
  const units = ['The hall', 'The clock was slow.', 'Nobody knew.'];
  const made = (more: object) => ({
    ...{
      id: 1,
      reply: null,
      unit: 11,
      start: 4,
      end: 9,
      quote: 'clock',
      kind: 'highlight' as const,
    },
    ...{ strokes: [], note: '', how: 'typed' as const, colour: 'amber' as const, ...more },
  });

  it('are marked by their unit in the whole book, and never moved', () => {
    const [, marked] = bookMarks(units, 10, [made({}), made({ quote: 'watch' })]);
    expect(marked).toEqual({ marked: [[4, 9]], found: [] });
    // In another part: nothing here.
    expect(bookMarks(units, 40, [made({})]).flatMap((unit) => unit.marked)).toEqual([]);
  });

  it('keep their colour in each unit, and tell of a note once, where they end', () => {
    const over = { end_unit: 12, end: 6, quote: 'clock was slow.\nNobody', note: 'Why?' };
    const [, first, last] = bookMarks(units, 10, [made({ ...over, colour: 'blue' })]);
    expect(first?.pencilled?.map(({ range, cut }) => [range, cut])).toEqual([[[4, 19], true]]);
    expect(last?.pencilled?.map(({ range, cut }) => [range, cut])).toEqual([[[0, 6], undefined]]);
    // One that begins before the part is marked in it all the same.
    expect(bookMarks(units.slice(2), 12, [made(over)])[0]?.marked).toEqual([[0, 6]]);
  });
});
