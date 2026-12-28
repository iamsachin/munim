import type {
  BookAsk,
  BookDetail,
  BookFound,
  BookMatch,
  BookSitting,
  Reading,
} from '../src/api/client';

/*
 * The owner's books, for the stand-in server: a shelf, and one book with text enough to turn its
 * pages. Its letters and units are counted from the text, as the real server counts them.
 */

const HOUR = 3_600_000;
const SAID = [
  'The clock in the hall had been slow for as long as anyone could remember, and nobody in the house had ever thought of putting it right.',
  'Visitors remarked on it. They took out their own watches, and looked from one to the other, and were told that it was eleven minutes behind and always had been.',
  'It was only when my aunt went away for the winter, and left me the keys, that I climbed on a chair and looked inside the case.',
  'There was a folded paper behind the pendulum. It said, in a hand I knew, that the clock was not slow at all.',
];
const span = (text: string, more: object = {}) => ({
  text,
  marks: [],
  href: null,
  to: null,
  ...more,
});
const paragraph = (text: string) => ({ type: 'paragraph', spans: [span(text)] });
const NAMES = ['The hall', 'What the paper said', 'Eleven minutes', 'Notes'];

const texts = NAMES.map((name, n) =>
  n === 3
    ? [name, 'The hand was her own.']
    : [name, ...Array.from({ length: 24 }, (_, i) => SAID[(i + n) % SAID.length] ?? '')],
);
const blocks = texts.map((units, n) => [
  { type: 'heading', level: 2, spans: [span(units[0] ?? '')] },
  ...units.slice(1).flatMap((text, i) => {
    // A mark that leads to the note at the end, a gap between two scenes, and a picture.
    if (n === 0 && i === 1)
      return [{ type: 'paragraph', spans: [span(text), span('1', { to: 76 })] }];
    if (n === 0 && i === 3) return [{ type: 'break' }, paragraph(text)];
    if (n === 1 && i === 2) {
      return [{ type: 'image', src: '/api/books/1/images/0', alt: 'The clock' }, paragraph(text)];
    }
    return [paragraph(text)];
  }),
]);
const lettersOf = (n: number) =>
  (texts[n] ?? []).reduce((sum, text) => sum + text.length, 0) + (n === 0 ? 1 : 0);
const parts = NAMES.map((title, n) => ({
  title,
  begins: true,
  first: texts.slice(0, n).reduce((sum, units) => sum + units.length, 0),
  start: NAMES.slice(0, n).reduce((sum, _, i) => sum + lettersOf(i), 0),
}));
const LETTERS = NAMES.reduce((sum, _, n) => sum + lettersOf(n), 0);

/** The letters before a unit of the book, and its text. */
function placed(unit: number) {
  const n = parts.findLastIndex((part) => part.first <= unit);
  const [part, units] = [parts[n], texts[n] ?? []];
  const before = units.slice(0, unit - (part?.first ?? 0));
  return {
    at: (part?.start ?? 0) + before.reduce((sum, text) => sum + text.length, 0),
    text: units[before.length] ?? '',
  };
}

export type Call = (
  call: string,
  path: string,
  body: Record<string, unknown>,
  query: URLSearchParams,
) => { status: number; data?: unknown; picture?: true } | undefined;

export function fakeBooks(now: number) {
  const at = (hours: number) => new Date(now - hours * HOUR).toISOString();
  const book = (id: number, title: string, author: string, more: Partial<BookDetail>) => ({
    id,
    title,
    author,
    year: null,
    shelf: 'want' as const,
    rating: 0,
    cover: null,
    letters: 400_000,
    at: 0,
    chapter: '',
    added_at: at(100 + id),
    read_at: null,
    finished_at: null,
    about: '',
    found: true,
    covers: [{ cover: '' as const, src: null }],
    format: 'EPUB',
    size: 1_100_000,
    language: 'en',
    series: '',
    series_number: '',
    mailed: false,
    about_in_file: false,
    publisher: '',
    translator: '',
    genres: [],
    isbn: '',
    unit: 0,
    char: 0,
    parts,
    contents: [],
    bookmarks: [],
    ...more,
  });
  let books: BookDetail[] = [];
  let asks: BookAsk[] = [];
  let reading: Reading = { books: [], current: null, sessions: [] };
  let sitting: BookSitting | null = null;
  let mail = { can: false, domain: '', address: '', senders: [] as string[], problem: '' };
  const pagesRead: Record<string, unknown>[] = [];
  // The number the next file added gets.
  let next = 9;
  let answer: 'found' | 'none' | 'down' = 'found';

  const handle: Call = (call, path, body, query) => {
    if (call === 'GET books') return { status: 200, data: books };
    if (call === 'GET books/sitting') return { status: 200, data: sitting };
    if (call === 'PUT books/mail') {
      mail = { ...mail, ...(body as Pick<typeof mail, 'address' | 'senders'>), problem: '' };
    }
    if (path === 'books/mail') return { status: 200, data: mail };
    // Words of a book said simply. Nothing is searched for, and the answer is there at once.
    if (/^POST books\/\d+\/explain$/.test(call)) {
      const { level } = body as { level: number };
      const said = {
        id: 900 + level,
        kind: 'explain',
        ...(body as object),
        status: 'done',
        verdict: '',
        says: '',
        why: level ? 'It ran a bit late.' : 'The clock was a little behind the real time.',
        terms: level ? [] : [{ term: 'Slow', means: 'of a clock, showing an earlier time' }],
        sources: [],
        problem: '',
        needs: '',
      };
      return { status: 200, data: said };
    }
    if (call === 'GET books/reading') return { status: 200, data: reading };
    if (call === 'GET books/matches') {
      const matches: BookMatch[] = [
        { key: '/works/OL1W', title: 'The Slow Clock', author: 'Ada Finch', year: 1931 },
        {
          key: '/works/OL2W',
          title: 'Slow Clocks and How to Mend Them',
          author: 'J. Orr',
          year: 1902,
        },
      ];
      return { status: 200, data: query.get('q') ? matches : [] };
    }
    if (call === 'POST books') {
      const added = book(next++, 'slow_clock_final', 'Unknown', { letters: LETTERS, found: false });
      books = [{ ...added, added_at: at(0) }, ...books];
      return { status: 201, data: books[0] };
    }
    if (call === 'GET words') {
      const word = query.get('word') ?? '';
      const slow = { kind: 'adjective', meanings: ['Taking a long time.', 'Of a clock: behind.'] };
      const data = word === 'slow' ? [{ word, entries: [slow] }] : [];
      return { status: 200, data };
    }
    const [, id, what, rest] = path.split('/');
    const one = books.find((b) => b.id === Number(id));
    if (!path.startsWith('books/')) return undefined;
    if (!one) return { status: 404, data: { detail: 'Not Found' } };
    const change = (patch: Partial<BookDetail>) => {
      const changed = { ...one, ...patch };
      books = books.map((b) => (b.id === one.id ? changed : b));
      return { status: 200, data: changed };
    };
    if (what === 'images' || what === 'cover') return { status: 200, picture: true };
    if (what === undefined) {
      if (call.startsWith('DELETE')) {
        books = books.filter((b) => b !== one);
        return { status: 204 };
      }
      if (!call.startsWith('PATCH')) return { status: 200, data: one };
      const { cover, ...patch } = body as Partial<BookDetail>;
      const src = one.covers.find((c) => c.cover === cover)?.src ?? null;
      return change({ ...patch, ...(cover === undefined ? {} : { cover: src }) });
    }
    if (what === 'details') {
      if (answer === 'down') {
        return {
          status: 502,
          data: { detail: "The book catalogue's server could not be reached." },
        };
      }
      if (body.again) return change({ series: 'The Slow Hours', series_number: '2' });
      if (answer === 'none' && !body.key) return { status: 200, data: one };
      const src = `/api/books/${String(one.id)}/cover/found?v=1`;
      return change({
        title: 'The Slow Clock',
        author: 'Ada Finch',
        year: 1931,
        found: true,
        about: 'A clock that is always eleven minutes behind, and why.',
        cover: src,
        covers: [
          { cover: 'found', src },
          { cover: '', src: null },
        ],
      });
    }
    // Answered by the server, among all the other highlights.
    if (what === 'highlights') return undefined;
    if (what === 'asks') {
      if (call.startsWith('DELETE')) asks = [];
      if (call.startsWith('POST')) {
        asks = [
          ...asks,
          {
            ...{ id: asks.length + 1, question: String(body.question), problem: '' },
            ...{ upto: body.upto as number | null, status: 'answered', asked_at: at(0) },
            answer:
              'It is not slow: a paper in the case says so [1].\nFrom general knowledge: clocks of that age often ran behind.',
            cites: [
              {
                ...{ quote: 'the clock was not slow at all', unit: 4, char: 78 },
                ...{ at: placed(4).at + 78, chapter: 'The hall' },
              },
            ],
          },
        ];
        return { status: 201, data: asks };
      }
      return call.startsWith('DELETE') ? { status: 204 } : { status: 200, data: asks };
    }
    if (what === 'parts') return { status: 200, data: { blocks: blocks[Number(rest)] } };
    if (what === 'place') {
      const [unit, char] = [Number(body.unit), Number(body.char)];
      const place = { at: placed(unit).at + char, shelf: 'reading' as const };
      change({ ...place, unit, char, read_at: at(0) });
      return { status: 200, data: place };
    }
    if (what === 'read') {
      pagesRead.push(body);
      return { status: 204 };
    }
    if (what === 'search') {
      const q = (query.get('q') ?? '').toLowerCase();
      const hits: BookFound[] = parts.flatMap((part, n) =>
        (texts[n] ?? []).flatMap((text, i) => {
          const start = text.toLowerCase().indexOf(q);
          return start < 0
            ? []
            : [
                {
                  ...{ unit: part.first + i, start, end: start + q.length, at: part.start },
                  ...{ chapter: part.title, before: text.slice(0, start) },
                  ...{
                    words: text.slice(start, start + q.length),
                    after: text.slice(start + q.length),
                  },
                },
              ];
        }),
      );
      return { status: 200, data: hits };
    }
    if (what === 'bookmarks') {
      const kept = one.bookmarks.filter((mark) => mark.id !== Number(rest));
      const [unit, char] = [Number(body.unit), Number(body.char)];
      const { at: before, text } = placed(unit);
      const made = { id: kept.length + 1, unit, char, at: before + char, words: text.slice(char) };
      const { data } = change({ bookmarks: call.startsWith('POST') ? [...kept, made] : kept });
      return { status: 200, data: data.bookmarks };
    }
    return undefined;
  };

  return {
    handle,
    count: () => books.length,
    find: (id: number) => books.find((b) => b.id === id),
    lettersAt: (unit: number) => placed(unit).at,
    /** The pages told of as they were left. */
    pagesRead,
    /** The last question asked, as it was sent. */
    asked: () => asks.at(-1),
    answers(as: typeof answer) {
      answer = as;
    },
    /** Mail can be read, but no address for books is set. */
    canMail() {
      mail = { ...mail, can: true, domain: 'news.example.com' };
    },
    /** Books can be mailed; one came today, and with it what is wrong with the last, if anything. */
    byMail(problem = '') {
      mail = {
        ...{ can: true, domain: 'news.example.com', problem },
        ...{ address: 'book@news.example.com', senders: ['me@example.com'] },
      };
      const came = book(8, 'Gitanjali', 'Rabindranath Tagore', { mailed: true, added_at: at(3) });
      books = [came, ...books];
    },
    /** Sessions with three books, the last of them the one being read. */
    fillReading() {
      const one = (id: number, letters: number, at: number, seconds: number, read: number) => ({
        ...{ id, title: books.find((b) => b.id === id)?.title ?? '', letters, at, seconds, read },
        ...{ sessions: 3, shelf: books.find((b) => b.id === id)?.shelf ?? ('want' as const) },
        ...{ listened: 0, heard: 0, plain: 0 },
      });
      const session = (days: number, seconds: number, from: number, to: number) => ({
        ...{ began_at: at(days * 24), seconds, letters: to - from, aloud: false },
        pieces: [[from, to]] as [number, number][],
      });
      reading = {
        current: 1,
        books: [
          one(1, 10_000, 7500, 420, 6000),
          one(2, 1_080_000, 248_000, 18_000, 248_000),
          one(5, 400_000, 0, 20_460, 400_000),
        ],
        sessions: [
          session(5, 180, 1800, 4000),
          session(3, 60, 4000, 4900),
          session(1, 180, 4900, 7500),
        ],
      };
    },
    /** The one being read was listened to as well, a while at one and a half times the speed. */
    listen() {
      const [first, ...others] = reading.books;
      if (!first) return;
      reading.books = [
        { ...first, sessions: 4, listened: 600, heard: 1400, plain: 900 },
        ...others,
      ];
      const aloud = { began_at: at(12), seconds: 600, letters: 1400, aloud: true };
      reading.sessions.push({ ...aloud, pieces: [[7500, 8900]] });
    },
    /** A shelf with books in every state. The first is the one being read. */
    fill() {
      // The first chapter, but for a sitting of ten minutes, which goes to its second page.
      sitting = {
        ...{ id: 1, at: 0 },
        stops: Array.from({ length: 11 }, (_, n) => ({
          ...{ sitting: 10 + 5 * n, minutes: n ? 3 : 2, to: n ? (parts[1]?.start ?? 0) : 1800 },
          ...{ ends: n ? ('chapter' as const) : ('page' as const), chapter: n ? 'The hall' : '' },
        })),
      };
      const cover = (id: number) => `/api/books/${String(id)}/cover/file?v=1`;
      books = [
        book(1, 'The Slow Clock', 'Ada Finch', {
          ...{ shelf: 'reading', letters: LETTERS, year: 1931, read_at: at(2) },
          ...{
            chapter: NAMES[0],
            at: 0,
            contents: parts.map((part) => ({
              text: part.title,
              depth: 0,
              unit: part.first,
              at: part.start,
            })),
          },
          about: 'A clock that is always eleven minutes behind, and why.',
          ...{ genres: ['Mystery', 'Clocks'], publisher: 'Blue Jar Press', isbn: '9780306406157' },
        }),
        book(2, 'The Moonstone', 'Wilkie Collins', {
          ...{
            shelf: 'reading',
            at: 248_000,
            letters: 1_080_000,
            read_at: at(30),
            cover: cover(2),
          },
        }),
        book(3, 'Middlemarch', 'George Eliot', { letters: 1_790_000, cover: cover(3) }),
        book(4, 'Notes on the binding of books that have come apart', '', {}),
        book(5, 'Frankenstein', 'Mary Shelley', { shelf: 'done', rating: 5, finished_at: at(900) }),
        book(6, 'Flatland', 'Edwin A. Abbott', { shelf: 'done', finished_at: at(2000) }),
      ];
    },
  };
}
