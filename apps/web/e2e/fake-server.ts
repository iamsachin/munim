import { readFileSync } from 'node:fs';
import type { Page } from '@playwright/test';
import type { Digests, Highlight } from '../src/api/client';
import { fakeBooks } from './fake-books';
import { fakeDiscover } from './fake-discover';
import { FAKE_ITEMS } from './fake-items';

/*
 * A stand-in for the server's account API, so screen tests stay fast, parallel and repeatable.
 * It follows the real contract (statuses, bodies, three wrong passphrases then a wait); that the
 * real server behaves this way is proven by its own tests and by real-server.spec.ts.
 */

/** The code the stand-in server takes as the one it mailed. */
export const GOOD_CODE = '48291357';
export const GOOD = 'four unrelated words';

export type State = 'setup' | 'signed_out' | 'locked' | 'open';

const HOUR = 3_600_000;

const SAMPLE_PNG = readFileSync(new URL('./sample.png', import.meta.url));

// Stand-ins for sites' own icons: plain coloured shapes, so a picture of a screen shows where
// an icon goes and that it is not Munim's own mark. The real server serves each site's file.
const shape = (fill: string, inner: string) =>
  `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 16 16"><rect width="16" height="16" rx="3" fill="${fill}"/>${inner}</svg>`;
const HN_ICON = shape(
  '#f60',
  '<path d="M4.5 3.5 8 9v4M11.5 3.5 8 9" stroke="#fff" stroke-width="1.8" fill="none"/>',
);
const YT_ICON = shape('#f00', '<path d="M6 4.5v7l6-3.5z" fill="#fff"/>');
const FEED_FILLS = ['#2a7', '#36c', '#a4c', '#c63'];
const feedIcon = (feed: number) =>
  shape(
    FEED_FILLS[feed % FEED_FILLS.length] ?? '#888',
    '<circle cx="8" cy="8" r="3" fill="#fff"/>',
  );
const NO_ICON_FEED = 5;
/** Where an item's icon is asked for, as the server says it: its feed's, or its source's own. */
const iconOf = (source: string, feed?: number | null) =>
  source === 'RSS'
    ? feed
      ? `/api/feeds/${String(feed)}/icon`
      : null
    : source === 'HN' || source === 'YT'
      ? `/api/sources/${source}/icon`
      : null;

const text = (value: string, extra: object = {}) => ({
  text: value,
  marks: [],
  href: null,
  ...extra,
});
const paragraph = (value: string) => ({ type: 'paragraph', spans: [text(value)] });

// A long text under headings, and its contents as the server would say them: each heading by
// the unit it is, and how far down the text it stands.
const LONG =
  'I started the year with 130 feeds and a habit of opening the reader whenever I was bored. By March the unread count had become a second inbox. What fixed it was not a feature. I stopped polling every fifteen minutes, moved to twice a day, and deleted any feed I had skipped ten times in a row.';
const CHAPTERS = [
  { text: 'Why I left the hosted readers', sub: false },
  { text: 'What wore me down', sub: true },
  { text: 'The server I ended up with', sub: false },
  { text: 'A year of upkeep', sub: false },
];
const chapteredBlocks = [
  paragraph(LONG),
  ...CHAPTERS.flatMap((chapter) => [
    { type: 'heading', level: chapter.sub ? 3 : 2, spans: [text(chapter.text)] },
    paragraph(LONG),
    paragraph(LONG),
    paragraph(LONG),
  ]),
];
const CONTENTS = CHAPTERS.map((chapter, n) => ({
  ...chapter,
  unit: 1 + n * 4,
  at: Math.round(((1 + n * 3) / 13) * 1000) / 1000,
}));

// A piece of Python as the real server sends it (`reader/code.py`), with a part of every kind.
const PYTHON = {
  type: 'code',
  text: 'from google import genai\n\nclient = genai.Client(http_options={"api_version": "v1beta"})\n\ndef ask(turn, retries=3):\n    # One question, tried again if it fails.\n    if turn is None:\n        return 42\n    return client.send(turn)\n',
  lang: 'Python',
  parts: [
    { text: 'from', kind: 'keyword' },
    { text: ' google ', kind: '' },
    { text: 'import', kind: 'keyword' },
    { text: ' genai\n\nclient = genai.Client(http_options={', kind: '' },
    { text: '"api_version"', kind: 'string' },
    { text: ': ', kind: '' },
    { text: '"v1beta"', kind: 'string' },
    { text: '})\n\n', kind: '' },
    { text: 'def', kind: 'keyword' },
    { text: ' ', kind: '' },
    { text: 'ask', kind: 'name' },
    { text: '(turn, retries=', kind: '' },
    { text: '3', kind: 'number' },
    { text: '):\n    ', kind: '' },
    { text: '# One question, tried again if it fails.', kind: 'comment' },
    { text: '\n    ', kind: '' },
    { text: 'if', kind: 'keyword' },
    { text: ' turn is ', kind: '' },
    { text: 'None', kind: 'keyword' },
    { text: ':\n        ', kind: '' },
    { text: 'return', kind: 'keyword' },
    { text: ' ', kind: '' },
    { text: '42', kind: 'number' },
    { text: '\n    ', kind: '' },
    { text: 'return', kind: 'keyword' },
    { text: ' client.send(turn)\n', kind: '' },
  ],
};

// A bare address in the sample article, and what the pages it links to are called.
const NOTES = 'https://fieldnotes.example/calendar/working-notes';
const EARLIER = 'https://fieldnotes.example/earlier';
const LINK_TITLES: Record<string, string> = {
  [EARLIER]: 'An earlier note on calendars',
  [NOTES]: 'Working notes: what a week view is for',
};
/** The sample article's links as the server lists them: in the order met, each with its icon. */
const richLinks = (id: number) =>
  Object.entries(LINK_TITLES).map(([href, title], n) => ({
    href,
    title,
    icon: `/api/items/${String(id)}/links/${String(n)}/icon`,
  }));

/** What a model said of a long article (`hasChapters` gives it its words). */
const JUDGED = {
  verdict: 'Skim it',
  lead: 'The good parts are 3 of its 11 minutes',
  why: 'Two sections are worth your time: what broke, and what it cost to put right.',
  partly: 0,
  strip: [
    { kind: 'good', size: 20 },
    { kind: 'none', size: 4 },
    { kind: 'fluff', size: 14 },
    { kind: 'low', size: 12 },
    { kind: 'selling', size: 10 },
  ],
  marks: [
    [0, 0, 89, 'good', 'First-hand, and says how much there was.'],
    [2, 90, 142, 'fluff', 'The first paragraph again.'],
    [3, 143, 175, 'low', 'A sweeping claim with nothing behind it.'],
    [4, 176, 293, 'selling', 'Praises the writer’s own way of doing it.'],
  ].map(([unit, start, end, kind, why]) => ({ reply: null, unit, start, end, kind, why })),
};

/** What some words are in simpler ones, and simpler still. */
const plainly = (asked: Record<string, unknown>) => ({
  status: 'done',
  why: asked.level
    ? 'Put everything in one place, and you stop opening the others.'
    : 'Once all that they read was kept in one place, there was no reason left to open each app.',
  terms: asked.level ? [] : [{ term: 'Archive', means: 'a place where things are kept for good' }],
});

/** What a check of some words found. */
const FOUND = {
  status: 'done',
  verdict: 'partly',
  says: 'Partly right',
  why: 'The amount is right, but it was measured over one year, which the sentence leaves out.',
  sources: [
    {
      url: 'https://records.example/year',
      title: 'The year’s own records',
      says: 'Gives the figure, with its limits.',
    },
    {
      url: 'https://review.example/later',
      title: 'A later review',
      says: 'Found a smaller effect elsewhere.',
    },
  ],
};

/** What follows a video's player: a description of two paragraphs, long enough to fold, then
 * its transcript under its heading. */
const describedBlocks = [
  paragraph(
    'Twelve units, two shelves and far too many cable ties. This is the full build, from the bare frame to the first boot, with every mistake left in. Parts list, wiring diagram and the spreadsheet of what it all cost are linked below, with the three things I would do differently.',
  ),
  paragraph('Chapters, sponsors and the music are listed at the end of the description.'),
  { type: 'heading', level: 2, spans: [text('Transcript (automatic captions)')] },
  paragraph(
    'all right so here we are in front of the rack and the first thing to say is that it is heavier than it looks',
  ),
  paragraph('the second thing is that you should measure the doorway before you build it'),
];

/** A paragraph, a table with a heading row, and a paragraph: units 0, then 1 to 18, then 19. */
const cell = (value: string) => [text(value)];
const tabledBlocks = [
  paragraph('Across four rounds the check got stricter and the runs got shorter.'),
  {
    type: 'table',
    head: true,
    rows: [
      ['Round', 'What we changed', 'Time', 'Check runs', 'Checked widths', 'Held-back widths'],
      ['1', 'First run', '34 min', '63', 'Stuck at 16.7%', '0 of 2 pass'],
      ['2', 'Fixed the half-pixel tolerance', '9 min', '15', '3 of 3 pass', '0 of 2 pass'],
    ].map((row) => row.map(cell)),
  },
  paragraph('The last round took longest, and passed everything it was checked on.'),
];

/** An essay long enough to scroll, with a footnote at its end: units 0 to 40, then the note. */
const footnotedBlocks = [
  {
    type: 'paragraph',
    spans: [text('It held up for a year'), text('1', { to: 41 }), text(', mostly.')],
  },
  ...Array.from({ length: 40 }, (_, n) => paragraph(`Paragraph ${String(n + 1)} of the essay.`)),
  {
    type: 'list',
    ordered: true,
    items: [[text('Apart from one week in March. '), text('Back', { to: 0 })]],
  },
];

/** The one article that shows every kind of block, so the screenshots cover them all. */
const RICH_TITLE = 'Designing a calendar that does less';
const richBlocks = (id: number) => [
  {
    type: 'paragraph',
    spans: [
      text('Most calendar views answer a question '),
      text('nobody asked', { marks: ['italic'] }),
      text(': what does the whole month look like. The question people ask is '),
      text('what is next', { marks: ['bold'] }),
      text(', and how long until it starts. '),
      text('An earlier note', { href: EARLIER }),
      text(' has the background. The working notes are at '),
      text(NOTES, { href: NOTES }),
      text(', kept up to date.'),
    ],
  },
  { type: 'heading', level: 2, spans: [text('What it shows')] },
  {
    type: 'list',
    ordered: false,
    items: [[text('Today, and nothing else')], [text('The next thing, with a countdown')]],
  },
  { type: 'image', src: `/api/items/${String(id)}/images/0`, alt: 'The one-day view' },
  { type: 'quote', spans: [text('A calendar is a list with opinions about time.')] },
  { type: 'quote', spans: [text('Take the opinions away and the list is enough.')] },
  { type: 'heading', level: 3, spans: [text('Configuration')] },
  {
    type: 'paragraph',
    spans: [text('Set '), text('view: next', { marks: ['code'] }), text(' and remove the rest:')],
  },
  {
    type: 'code',
    text: 'calendar:\n  view: next\n  show_month: false',
    // As the server sends it: the language it took the code for, and its parts.
    lang: 'YAML',
    parts: [
      { text: 'calendar', kind: 'name' },
      { text: ':\n  ', kind: '' },
      { text: 'view', kind: 'name' },
      { text: ': next\n  ', kind: '' },
      { text: 'show_month', kind: 'name' },
      { text: ': false', kind: '' },
    ],
  },
  { type: 'image', src: `/api/items/${String(id)}/images/1`, alt: 'The month view it replaces' },
];

/** The moment every screen test runs at, so ages and dates in screenshots never change. */
export const NOW = Date.parse('2026-11-14T12:00:00Z');

export async function fakeServer(page: Page, start: State = 'open') {
  let state = start;
  let passphrase = GOOD;
  let wrong = 0;
  let minutes: number | null = 15;
  const ago = (ms: number) => new Date(NOW - ms).toISOString();
  // What each provider lists for a key it accepts. Made up, as the design's samples were.
  const offered: Record<string, string[]> = {
    openai: ['gpt-5.5', 'gpt-5.4-mini'],
    anthropic: ['claude-opus-5-5', 'claude-sonnet-5-5', 'claude-haiku-5-5'],
  };
  const aiKeys: Record<string, { tail: string; ok: boolean; models: string[] } | null> = {
    openai: { tail: '4f2a', ok: true, models: offered.openai ?? [] },
    anthropic: null,
  };
  const none = { provider: null, model: null } as { provider: string | null; model: string | null };
  let aiFeatures = [
    { feature: 'digest', provider: 'openai', model: 'gpt-5.4-mini' },
    { feature: 'ask', provider: 'openai', model: 'gpt-5.5' },
    { feature: 'watch', provider: 'openai', model: 'gpt-5.4-mini' },
    { feature: 'worth', provider: 'openai', model: 'gpt-5.4-mini' },
    { feature: 'fact', provider: 'openai', model: 'gpt-5.4-mini' },
    { feature: 'explain', provider: 'openai', model: 'gpt-5.4-mini' },
    { feature: 'discover', provider: 'openai', model: 'gpt-5.4-mini' },
    { feature: 'transcript', provider: 'openai', model: 'gpt-5.4-mini' },
  ] as ({ feature: string } & typeof none)[];
  const HN_THREAD = {
    item_id: 1,
    source: 'HN',
    title: 'Ask HN: How do you keep track of long discussions?',
    origin: '208 points',
    icon: iconOf('HN'),
    // The words of the item a citation rests on, if any, and the reply they are in.
    quote: '',
    reply: null as number | null,
    who: '',
  };
  const ARCHIVE_THREAD = {
    item_id: 3,
    source: 'HN',
    title: 'Show HN: A local-first archive for everything you read',
    origin: '612 points',
    icon: iconOf('HN'),
    quote: '',
    reply: null as number | null,
    who: '',
  };
  // What was asked: one worked example, as the design has, about sources this install reads.
  const SAMPLE_ASK = {
    id: 2,
    question: 'What did people say about keeping feeds in sync this week?',
    scope: 'everything',
    follows: null as number | null,
    about: null as typeof HN_THREAD | null,
    status: 'answered',
    answer:
      'Three items touch on it. On Hacker News the consensus is to cache aggressively and poll less often [1]. Wire Notes argues that a sync protocol should be boring, because the clever ones lose data [2]. Wire Talks shows conflict-free sync in a twelve-minute video [3].',
    problem: '',
    named: '',
    cites: [
      HN_THREAD,
      {
        item_id: 2,
        source: 'RSS',
        title: 'The case for boring sync protocols',
        origin: 'Wire Notes',
        icon: iconOf('RSS', NO_ICON_FEED),
        quote: '',
        reply: null,
        who: '',
      },
      {
        item_id: 3,
        source: 'YT',
        title: 'Conflict-free sync explained in 12 minutes',
        origin: 'Wire Talks',
        icon: iconOf('YT'),
        quote: '',
        reply: null,
        who: '',
      },
    ],
    asked_at: ago(2 * 3_600_000),
  };
  // And an earlier one about a single post, whose questions are one conversation.
  const SAMPLE_POST_ASK = {
    ...SAMPLE_ASK,
    id: 1,
    question: 'Summarize this thread',
    scope: 'item',
    about: ARCHIVE_THREAD,
    // Each claim rests on words of a reply in the thread, which its citation shows.
    answer:
      'Readers think it was right to build export before anything else [1].\n\nOne asks how large the index gets for ten thousand articles, and the author says about 400 MB with full text [2].',
    cites: [
      {
        ...ARCHIVE_THREAD,
        quote: 'Export as the first feature is the right call',
        reply: 0,
        who: 'pfk',
      },
      { ...ARCHIVE_THREAD, quote: 'About 400 MB with full text', reply: 2, who: 'author' },
    ],
    asked_at: ago(5 * 3_600_000),
  };
  let asks = [SAMPLE_POST_ASK, SAMPLE_ASK];
  // The latest digests, as the design has them, about what this install reads. Digest is on.
  // The site a digest's item is on, said on a card with no picture.
  const SITES: Partial<Record<string, string>> = {
    HN: 'localfirst.example',
    RSS: 'lowtech.example',
    YT: 'youtube.com',
  };
  const named = (...ids: number[]) =>
    ids.flatMap((id) => {
      const item = FAKE_ITEMS.find((one) => one.id === id);
      return item
        ? [
            {
              ...ARCHIVE_THREAD,
              item_id: id,
              source: item.source,
              title: item.title,
              origin: item.origin,
              icon: iconOf(item.source, item.feed),
              // What the item is: the first words of its own text, its still, how many replied.
              opening: item.paragraphs[0] ?? '',
              thumb: item.source === 'YT' ? `/api/items/${String(id)}/images/0` : null,
              replies: item.replies,
              // The site its page is on, said on a card that has no picture.
              site: SITES[item.source] ?? '',
              site_icon: null,
            },
          ]
        : [];
    });
  const day = (daysAgo: number) => ago(daysAgo * 24 * 3_600_000).slice(0, 10);
  // The design's watches, each with how many items matched it this week, and their matches.
  const watching = (
    id: number,
    name: string,
    kind: string,
    week: number,
    hoursAgo: number | null,
    matched: number[],
  ) => ({
    id,
    name,
    kind,
    on: true,
    on_x: false,
    week,
    total: week * 3,
    last: hoursAgo === null ? null : ago(hoursAgo * 3_600_000),
    problem: '',
    matched,
  });
  let watches = [
    watching(1, 'rate limits', 'keyword', 7, 15, [1]),
    watching(2, '@lena_builds', 'person', 3, 4, [2]),
    watching(3, 'local-first', 'topic', 5, 4, [3]),
    watching(4, 'kiln', 'keyword', 4, 8, [6]),
    watching(5, 'Actual Budget', 'keyword', 0, null, []),
  ];
  const matchesOfWatch = (watch: (typeof watches)[number]) =>
    watch.matched.flatMap((id) => {
      const item = FAKE_ITEMS.find((one) => one.id === id);
      return item
        ? [
            {
              watch: watch.name,
              judged: watch.kind === 'topic',
              item_id: item.id,
              source: item.source,
              title: item.title,
              icon: iconOf(item.source, item.feed),
              published_at: ago(item.hoursAgo * 3_600_000),
            },
          ]
        : [];
    });
  const watchesTold = () => ({
    // The server tells more than a watch needs here (which items matched); that is harmless.
    watches,
    matches: watches
      .filter((watch) => watch.on)
      .flatMap(matchesOfWatch)
      .sort((a, b) => b.published_at.localeCompare(a.published_at)),
  });
  // X has no token until one is pasted in.
  let xState = { connected: false, tail: '', synced_at: null as string | null, problem: '' };
  // Newsletters are set up, with three senders: one that can be unsubscribed from, one that
  // cannot, one already blocked.
  let newsletters = {
    set_up: true,
    address: 'read@news.example.com',
    problem: '',
    synced_at: ago(0.2 * HOUR) as string | null,
    senders: [
      {
        id: 1,
        name: 'Low Tech Weekly',
        address: 'hello@lowtech.example',
        emails: 12,
        last_at: ago(20 * HOUR) as string | null,
        blocked: false,
        can_unsubscribe: true,
        unsubscribed_at: null as string | null,
      },
      {
        id: 2,
        name: 'Plain Crypto Letters',
        address: 'letters@plaincrypto.example',
        emails: 3,
        last_at: ago(5 * 24 * HOUR),
        blocked: false,
        can_unsubscribe: false,
        unsubscribed_at: null,
      },
      {
        id: 3,
        name: 'Deals Daily',
        address: 'offers@deals.example',
        emails: 1,
        last_at: ago(9 * 24 * HOUR),
        blocked: true,
        can_unsubscribe: false,
        unsubscribed_at: null,
      },
    ],
  };
  // The replies folded, each as "item reply".
  const folded = new Set<string>();
  // The AI box on an open item is hidden until asked for.
  let aiTools = false;
  let digestsOn = true;
  let digests = {
    daily: {
      id: 1,
      kind: 'daily',
      day: day(0),
      lead: 'Eighteen new items since yesterday morning. The busiest discussion is the Hacker News thread on a local-first reading archive, and two of your feeds published long pieces.',
      sections: [
        {
          head: 'Threads worth opening',
          text: 'The Show HN thread has 388 comments, mostly about storage format and import. The SQLite thread argues over using it as an application file format.',
          cites: named(3, 8),
        },
        {
          head: 'From your feeds',
          text: 'Low Tech Notes published a year in review of running a feed reader. Plain Crypto posted notes on end-to-end encryption for small apps.',
          cites: named(5, 11),
        },
        {
          head: 'Video',
          text: 'Two new videos, about half an hour in total: a home server rack build, and conflict-free sync explained.',
          cites: named(4, 10),
        },
      ],
      problem: '',
      again: false,
      written_at: ago(3 * 3_600_000),
    },
    weekly: {
      id: 2,
      kind: 'weekly',
      day: day(0),
      lead: 'Sync and local-first storage came up in four separate sources this week. Most of what came in was from Hacker News and your feeds.',
      sections: [
        {
          head: 'Most discussed',
          text: 'The largest thread was the Show HN archive post, followed by the one on SQLite as an application file format.',
          cites: named(3, 8),
        },
      ],
      problem: '',
      again: false,
      written_at: ago(3 * 3_600_000),
    },
  } as Pick<Digests, 'daily' | 'weekly'>;
  // Earlier digests by kind and day: none until a test asks for them.
  const earlier = new Map<string, NonNullable<Digests['daily']>>();
  // How many sources the sidebar says have a problem, if a test said.
  let problems = 0;
  // When the owner last had each source checked, and the ones being checked.
  const checkedNow = new Set<string>();
  let checking: string[] = [];
  // Spend, with the design's sample figures: prices for the two models in use, a limit, and
  // what each feature used this month and last.
  let aiLimit: number | null = 10;
  let aiPrices = [
    { provider: 'openai', model: 'gpt-5.4-mini', input: 0.15, output: 0.6 },
    { provider: 'openai', model: 'gpt-5.5', input: 2.5, output: 10 },
  ];
  const used = (
    feature: string,
    model: string,
    requests: number,
    tokens_in: number,
    tokens_out: number,
    cost: number | null,
  ) => ({ feature, model, requests, tokens_in, tokens_out, cost });
  // The activity log: a morning of runs, a search of X, a page that was refused and two calls.
  const line = (
    minutes: number,
    source: string,
    what: string,
    found: number,
    problem = '',
    call: { tokens_in: number; tokens_out: number; cost: number | null } | null = null,
  ) => ({
    at: ago(minutes * 60_000),
    source,
    what,
    found,
    problem,
    tokens_in: call?.tokens_in ?? null,
    tokens_out: call?.tokens_out ?? null,
    cost: call?.cost ?? null,
  });
  const logged = [
    line(2, 'AI', 'Ask · gpt-5.5', 0, '', { tokens_in: 18_400, tokens_out: 620, cost: 0.0582 }),
    line(6, 'RSS', '12 feeds', 2, 'The Slow Server: The address answers 404.'),
    line(6, 'HN', 'Front page', 4),
    line(6, 'NL', 'news@example.com', 0),
    line(31, 'WEB', 'https://thin.example/login', 0, 'This page has too little text to keep.'),
    line(48, 'X', 'rate limits', 3),
    line(48, 'X', '@lena_builds', 0, 'X answered 402, so nothing was fetched.'),
    line(53, 'YT', 'Subscriptions', 1),
    line(60, 'AI', 'Watch matching · gpt-5.4-mini', 0, '', {
      tokens_in: 2_100,
      tokens_out: 40,
      cost: null,
    }),
    line(66, 'RSS', '12 feeds', 0),
  ];
  let activity: 'logged' | 'empty' | 'failing' = 'logged';
  let aiUsage = {
    this: {
      rows: [
        used('digest', 'gpt-5.4-mini', 14, 412_300, 18_900, 0.31),
        used('ask', 'gpt-5.5', 37, 1_204_000, 41_200, 3.42),
        used('watch', 'gpt-5.4-mini', 512, 603_000, 5_100, 0.47),
      ],
      cost: 4.2,
    },
    last: {
      rows: [
        used('digest', 'gpt-5.4-mini', 31, 905_000, 41_000, 0.68),
        used('ask', 'gpt-5.5', 64, 2_010_000, 72_400, 5.91),
        used('watch', 'gpt-5.4-mini', 1_340, 1_612_000, 13_400, 1.26),
      ],
      cost: 7.85,
    },
  };
  // The design's sample highlights. Their places are unknown, so each is found by its words,
  // as a highlight is when the text it was made in has changed.
  const sample = (
    quote: string,
    note: string,
    // Null for a passage of an answer, which has an `ask_id` in place of an `item_id`.
    source: string | null,
    title: string,
    origin: string,
    hoursAgo: number,
  ) => ({ quote, note, source, title, origin, created_at: ago(hoursAgo * 3_600_000) });
  // What a highlight made here is; one from an iPad can be more (`pencil()` below).
  const PLAIN: Pick<
    Highlight,
    | 'kind'
    | 'strokes'
    | 'how'
    | 'ink'
    | 'digest_id'
    | 'digest_kind'
    | 'digest_day'
    | 'picture'
    | 'colour'
    | 'book_id'
    | 'at'
  > = {
    kind: 'highlight',
    strokes: [],
    how: 'typed',
    ink: null,
    digest_id: null,
    digest_kind: null,
    digest_day: null,
    picture: null,
    colour: 'amber',
    book_id: null,
    at: null,
  };
  let highlights = [
    sample(
      'Recovery is where most schemes quietly give the server a copy of the key.',
      'Check this against our own recovery flow.',
      'RSS',
      'Notes on end-to-end encryption for small apps',
      'Plain Crypto',
      2,
    ),
    sample(
      'Chunking by reply tree beats chunking by length.',
      '',
      'HN',
      'Summarizing 400-comment threads: what actually works',
      '152 points',
      26,
    ),
    sample(
      'Incremental sync is fast until it is wrong, and when it is wrong it is wrong silently.',
      'Good argument for a weekly full check.',
      'RSS',
      'The case for boring sync protocols',
      'Wire Notes',
      120,
    ),
    sample(
      'Export should be the first feature, not the last.',
      '',
      'X',
      'Small thing: export should be the first feature',
      '@lena_builds',
      121,
    ),
    sample(
      'The airflow section at 9:40 is the part most people skip.',
      'Rewatch before ordering fans.',
      'YT',
      'Building a home server rack from scratch',
      'Bench Hours',
      144,
    ),
  ].map((highlight, n) => ({
    ...highlight,
    id: n + 1,
    item_id: FAKE_ITEMS.find((item) => item.title === highlight.title)?.id ?? null,
    ask_id: null as number | null,
    reply: null as number | null,
    unit: 0,
    start: 0,
    end: 0,
    ...PLAIN,
  }));
  // YouTube, connected as the design shows it. `youtubeFresh()` below puts it back to nothing.
  let youtube = {
    configured: true,
    connected: true,
    account: 'Your subscriptions',
    synced_at: ago(9 * 60_000) as string | null,
    problem: '',
    redirect_uri: 'http://localhost:4173/api/sources/youtube/callback',
    redirect_ok: true,
  };
  let hackerNews: { enabled: boolean; synced_at: string | null; problem: string } = {
    enabled: true,
    synced_at: ago(2 * 60_000),
    problem: '',
  };
  let devices = [
    { id: 1, name: 'Chrome on macOS', last_seen: ago(0), current: true },
    { id: 2, name: 'Safari on iPhone', last_seen: ago(2 * HOUR), current: false },
    { id: 3, name: 'Firefox on Linux', last_seen: ago(6 * 24 * HOUR), current: false },
  ];

  // The stream. Saved and queued times follow the published time until a test changes them.
  const items = FAKE_ITEMS.map((item) => ({
    ...item,
    savedAt: item.saved ? ago((item.hoursAgo - 0.5) * HOUR) : null,
    laterAt: item.later ? ago((item.hoursAgo - 0.5) * HOUR) : null,
  }));
  type Stored = (typeof items)[number];
  // How far down each begun item the owner has read. None is begun until a test says so.
  const progress = new Map<number, number>();
  // The item whose text is an essay with a footnote, if a test asked for one.
  let footnoted: number | undefined;
  // Whether a search looks in text and replies too, and how many items a list gives at most.
  let deep = false;
  // Whether each thing asked about is worth reading, and whether the model has answered.
  let reading = false;
  const worths = new Map<string, 'asked' | 'done'>();
  // What was checked in each item. One is being searched for while `reading` is on.
  const facts = new Map<number, Record<string, unknown>[]>();
  // Where a video's transcript stands, if a test said or the owner asked for it.
  const transcripts = new Map<number, string>();
  // Why it is missing, if a test said.
  const whys = new Map<number, { head: string; text: string; judged: boolean }>();
  // The videos whose transcript came because it was asked for.
  const fetched = new Set<number>();
  // The video whose description is long and whose transcript follows it, if a test asked.
  let described: number | undefined;
  let paged: number | undefined;
  // The item whose text has a piece of Python in it, if a test asked for one.
  let coded: number | undefined;
  // An item whose text is long and has headings: enough of them for a list to move by.
  let chaptered: number | undefined;
  // The post whose linked page is still being fetched, if a test said so.
  let fetching: number | undefined;
  // The owner's tags, by the number of the item or the highlight that has them.
  const itemTags = new Map<number, string[]>();
  const highlightTags = new Map<number, string[]>();
  /** Tags as the server keeps them: lower case, each once. */
  const tidy = (names: unknown) => [
    ...new Set((names as string[]).map((name) => name.trim().toLowerCase()).filter(Boolean)),
  ];
  // The item whose text has a table in it, if a test asked for one.
  let tabled: number | undefined;
  // Sites worth following: none, until a test says pages were saved from two. One names a feed
  // and one does not.
  let suggesting = false;
  const passed = new Set<string>();
  const followed = new Set<string>();
  const suggested = () =>
    (suggesting
      ? [
          {
            host: 'essays.example',
            pages: [
              { id: 2, title: 'How to do great work', at: ago(2 * 24 * HOUR) },
              { id: 2, title: 'The bus ticket theory of genius', at: ago(9 * 24 * HOUR) },
            ],
          },
          {
            host: 'tornpaper.example',
            pages: [{ id: 2, title: 'Writing a parser by hand', at: ago(26 * HOUR) }],
          },
        ]
      : []
    ).filter((site) => !passed.has(site.host) && !followed.has(site.host));
  const FOUND_SITES = [
    {
      feed: 'https://skift.example/feed.xml',
      title: 'Skift',
      host: 'skift.example',
      about: 'Travel news, airline news, hotel news and tourism news.',
      followers: 35953,
    },
    {
      feed: 'https://trek.example/rss.xml',
      title: 'Trekking and Photography in the Himalaya',
      host: 'trek.example',
      about: '',
      followers: 87,
    },
  ];
  // Whether what is read says how it begins, as the server has it do. Off until a test asks:
  // the screens were approved with rows one line tall.
  let openings = false;
  const READ = ['NL', 'RSS', 'WEB'];
  // What a model said of items asked about before.
  const verdicts = new Map<number, string>();
  const row = (item: Stored) => ({
    id: item.id,
    source: item.source,
    title: item.title,
    origin: item.origin,
    sub: item.sub,
    opening: (openings && READ.includes(item.source) && item.paragraphs[0]) || '',
    replies: item.replies,
    published_at: ago(item.hoursAgo * HOUR),
    // About 230 words to the minute, as the server reckons it.
    words: item.minutes * 230 - 17,
    minutes: item.minutes,
    progress: progress.get(item.id) ?? 0,
    unread: item.unread,
    saved_at: item.savedAt,
    later_at: item.laterAt,
    media: item.media,
    // A YouTube video has its still; the other samples have none, as before.
    thumb: item.source === 'YT' ? `/api/items/${String(item.id)}/images/0` : null,
    // What stands for it on Today: a still, or an article's picture for two of the articles.
    picture:
      item.source === 'YT' || [5, 18].includes(item.id)
        ? `/api/items/${String(item.id)}/images/0`
        : null,
    icon: iconOf(item.source, item.feed),
    tags: [...(itemTags.get(item.id) ?? [])].sort(),
    by: ['X', 'YT', 'NL'].includes(item.source) ? item.origin : item.source === 'HN' ? 'ann' : '',
    site: ['RSS', 'HN'].includes(item.source) ? 'paper.example' : '',
    verdict: verdicts.get(item.id) ?? '',
  });
  // The story a test says is in several places: its items, the one that leads first. A
  // newsletter among them only mentions it, and keeps its row.
  let story: number[] = [];
  const storied = () => story.flatMap((id) => items.find((item) => item.id === id) ?? []);
  const copies = () =>
    storied()
      .slice(1)
      .filter((item) => item.source !== 'NL');
  const places = (id: number) =>
    story.includes(id) && items.find((item) => item.id === id)?.source !== 'NL'
      ? storied()
          .filter((item) => item.id !== id)
          .map((item) => ({
            id: item.id,
            source: item.source,
            title: item.title,
            origin: item.origin,
            icon: iconOf(item.source, item.feed),
            published_at: ago(item.hoursAgo * HOUR),
            minutes: item.minutes,
          }))
      : [];
  // What is muted. Here a mute hides by a title's words or by who posted, which is enough to
  // see a list change; the server's own rules have their tests there.
  let mutes: { id: number; kind: string; name: string }[] = [];
  const unmuted = new Set<number>();
  const hidesOf = (mute: { kind: string; name: string }, item: Stored) =>
    !unmuted.has(item.id) &&
    item.source !== 'WEB' &&
    !isKept(item) &&
    (mute.kind === 'word' ? item.title : mute.kind === 'site' ? row(item).site : row(item).by)
      .toLowerCase()
      .includes(mute.name.toLowerCase());
  const muterOf = (item: Stored) => mutes.find((mute) => hidesOf(mute, item));
  const muteTold = (mute: (typeof mutes)[number]) => ({
    ...mute,
    week: items.filter((item) => hidesOf(mute, item)).length,
  });
  // What is told on the iPhone. The counts are made up; what a choice does to them is not.
  const notify = {
    on: true,
    quiet: true,
    at_most: 5,
    summary_at: 18,
    titles: true,
  };
  const notifyRules = new Map([
    ['NL/', 'now'],
    ['NL/Shop offers', 'off'],
    ['RSS/1', 'now'],
    ['W/', 'summary'],
    ['D/', 'now'],
    ['P/', 'now'],
  ]);
  const NOTIFY_GROUPS: [string, string, [string, string, number][]][] = [
    [
      'NL',
      'Newsletters',
      [
        ['TLDR AI', 'TLDR AI', 5],
        ['Low Tech Weekly', 'Low Tech Weekly', 1],
        ['Shop offers', 'Shop offers', 6],
      ],
    ],
    [
      'RSS',
      'RSS feeds',
      [
        ['1', 'Field Notes', 2],
        ['5', 'Wire Notes', 84],
      ],
    ],
    ['YT', 'YouTube', [['Workshop Hours', 'Workshop Hours', 1]]],
    ['HN', 'Hacker News', []],
    [
      'W',
      'Watches',
      [
        ['1', 'self-hosting', 12],
        ['2', 'Postgres 19', 3],
      ],
    ],
    [
      'D',
      'Digest is ready',
      [
        ['daily', 'Daily', 7],
        ['weekly', 'Weekly', 1],
      ],
    ],
    ['P', 'A source stops working', []],
  ];
  const notifications = () => {
    const sums: Record<string, number> = { off: 0, summary: 0, now: 0 };
    const by: string[] = [];
    const groups = NOTIFY_GROUPS.map(([id, name, own]) => {
      const how = notifyRules.get(`${id}/`) ?? 'off';
      const alone = { HN: 190, P: 1 }[id] ?? 0;
      const children = own.map(([which, called, week]) => {
        const apart = notifyRules.get(`${id}/${which}`);
        return { which, name: called, week, how: apart ?? how, apart: apart !== undefined };
      });
      let atOnce = 0;
      for (const one of [...children, { how, week: alone }]) {
        sums[one.how] = (sums[one.how] ?? 0) + one.week;
        if (one.how === 'now') atOnce += one.week;
      }
      if (atOnce) by.push(`${name} ${String(atOnce)}`);
      const week = children.reduce((n, child) => n + child.week, alone);
      return { id, name, how, summary: id !== 'D' && id !== 'P', week, children };
    });
    const { off = 0, summary = 0, now = 0 } = sums;
    const most = notify.at_most ? Math.min(now, notify.at_most * 7) : now;
    return {
      ...{ configured: true, phones: 1, here: false, ...notify },
      groups,
      week: { now: most, by, summary: summary + now - most, quiet: off },
    };
  };
  /** A highlight as the server tells it: with the icon of what it was taken from. */
  const told = <T extends { id: number; source: string | null; origin: string }>(highlight: T) => ({
    ...highlight,
    tags: [...(highlightTags.get(highlight.id) ?? [])].sort(),
    icon:
      highlight.source &&
      iconOf(highlight.source, feeds.find((feed) => feed.title === highlight.origin)?.id),
  });
  const newest = (key: 'savedAt' | 'laterAt') => (a: Stored, b: Stored) =>
    (b[key] ?? '').localeCompare(a[key] ?? '');

  // Feeds, as the server lists them: by title.
  const feeds = [
    { id: 1, title: 'Field Notes' },
    { id: 2, title: 'Low Tech Notes' },
    { id: 3, title: 'Plain Crypto' },
    { id: 4, title: 'Release notes' },
    { id: 5, title: 'Wire Notes' },
  ].map((f) => ({
    ...f,
    url: `https://feeds.example/${String(f.id)}.xml`,
    problem: '',
    fetched_at: new Date(NOW - 31 * 60_000).toISOString(),
  }));
  /** Saved, queued or highlighted: such an item stays when its feed is removed. */
  const isKept = (item: (typeof items)[number]) =>
    !!item.savedAt ||
    !!item.laterAt ||
    !!itemTags.get(item.id)?.length ||
    highlights.some((h) => h.item_id === item.id);
  const listed = () =>
    [...feeds]
      .sort((a, b) => a.title.localeCompare(b.title))
      .map((f) => ({
        ...f,
        articles: items.filter((item) => item.feed === f.id).length,
        kept: items.filter((item) => item.feed === f.id && isKept(item)).length,
      }));

  const books = fakeBooks(NOW);
  const discover = fakeDiscover(
    NOW,
    () => !!aiFeatures.find((choice) => choice.feature === 'discover')?.model,
  );

  await page.route('**/api/**', async (route) => {
    const request = route.request();
    const path = new URL(request.url()).pathname.slice('/api/'.length);
    // A file is sent as a form, which is not JSON.
    const form = request.headers()['content-type']?.startsWith('multipart/') ?? false;
    const body = (form ? {} : (request.postDataJSON() ?? {})) as Record<string, unknown>;
    const reply = (status: number, data?: unknown) =>
      route.fulfill({
        status,
        contentType: 'application/json',
        body: data === undefined ? '' : JSON.stringify(data),
      });
    const refuse = (status: number, detail: string) => reply(status, { detail });

    /** Mirrors the server's one passphrase check. Returns true if it answered with a refusal. */
    const refused = async (value: unknown, status = 401) => {
      if (wrong >= 3) {
        await reply(429, { detail: 'Too many attempts.', wait_seconds: 30 });
        return true;
      }
      if (value !== passphrase) {
        wrong += 1;
        await refuse(status, 'That passphrase is not right.');
        return true;
      }
      wrong = 0;
      return false;
    };
    const tooShort = (value: unknown) => typeof value !== 'string' || value.length < 12;

    const call = `${request.method()} ${path}`;
    if (call === 'GET session') return reply(200, { state, sign_in: 'passphrase' });
    // Where sign-in is by email: a code is "mailed", and the one below is the right one.
    if (call === 'POST sign-in/code' || call === 'POST confirm/code') return reply(204);
    if (call === 'POST sign-in/code/confirm') {
      if (body.code !== GOOD_CODE) {
        return refuse(401, 'That code is not right, or is no longer good. Ask for a new one.');
      }
      state = 'open';
      return reply(200, { state, sign_in: 'email' });
    }
    if (call === 'POST setup') {
      if (state !== 'setup') return refuse(409, 'Munim is already set up.');
      if (tooShort(body.passphrase)) return refuse(422, 'Use at least 12 characters.');
      passphrase = body.passphrase as string;
      state = 'open';
      return reply(200, { state });
    }
    if (call === 'POST sign-in') {
      if (await refused(body.passphrase)) return;
      state = 'open';
      return reply(200, { state });
    }

    // Everything below needs a session.
    if (state === 'setup' || state === 'signed_out') return refuse(401, 'Unauthorized');
    if (call === 'POST sign-out') {
      state = 'signed_out';
      return reply(204);
    }
    if (call === 'POST lock') {
      state = 'locked';
      return reply(204);
    }
    if (call === 'POST unlock') {
      if (await refused(body.passphrase, 403)) return;
      state = 'open';
      return reply(200, { state });
    }

    // Everything below needs the session to be open.
    if (state === 'locked') return refuse(423, 'Locked');
    if (call === 'POST active') return reply(204);
    const said = books.handle(call, path, body, new URL(request.url()).searchParams);
    if (said?.picture) return route.fulfill({ contentType: 'image/png', body: SAMPLE_PNG });
    if (said) return reply(said.status, said.data);
    const found = discover.handle(call, path, body, new URL(request.url()).searchParams);
    if (found) return reply(found.status, found.data);
    if (call === 'GET devices') return reply(200, devices);
    if (call === 'GET ai-tools') return reply(200, { shown: aiTools });
    if (call === 'PUT ai-tools') {
      aiTools = Boolean(body.shown);
      return reply(200, { shown: aiTools });
    }
    if (call === 'GET lock-settings') return reply(200, { minutes });
    if (call === 'GET security') {
      const sealed = Object.values(aiKeys).filter(Boolean).length;
      return reply(200, { master_key: 'file', sealed, sign_ins: youtube.configured ? 1 : 0 });
    }
    if (call === 'PUT lock-settings') {
      minutes = body.minutes as number | null;
      return reply(200, { minutes });
    }
    if (call === 'GET highlights') {
      return reply(
        200,
        [...highlights]
          .sort((a, b) => b.created_at.localeCompare(a.created_at) || b.id - a.id)
          .map(told),
      );
    }
    if (call === 'GET highlights/today') {
      return reply(
        200,
        [...highlights]
          .sort((a, b) => a.created_at.localeCompare(b.created_at))
          .slice(0, 3)
          .map(told),
      );
    }
    if (call === 'POST highlights/markdown') {
      // As the server writes them, without its grouping.
      const wanted = highlights.filter((h) => (body.ids as number[]).includes(h.id));
      const markdown = wanted.map(({ title, origin, quote, note }) =>
        [`# ${title}`, `${origin}  \nhttps://example.com/item`, `> ${quote}`, note]
          .filter(Boolean)
          .join('\n\n'),
      );
      return reply(200, { markdown: `${markdown.join('\n\n')}\n` });
    }
    const [, itemId] = /^POST items\/(\d+)\/highlights$/.exec(call) ?? [];
    if (itemId) {
      const item = items.find((candidate) => candidate.id === Number(itemId));
      if (!item) return refuse(404, 'Not Found');
      const made = {
        id: Math.max(0, ...highlights.map((highlight) => highlight.id)) + 1,
        item_id: item.id,
        ask_id: null,
        source: item.source,
        title: item.title,
        origin: item.origin,
        note: '',
        created_at: ago(0),
        reply: (body.reply ?? null) as number | null,
        unit: Number(body.unit),
        start: Number(body.start),
        end: Number(body.end),
        end_unit: (body.end_unit as number | null) ?? null,
        quote: String(body.quote),
        ...PLAIN,
      };
      highlights = [...highlights, made];
      return reply(201, told(made));
    }
    const [, askId] = /^POST asks\/(\d+)\/highlights$/.exec(call) ?? [];
    if (askId) {
      const asked = asks.find((candidate) => candidate.id === Number(askId));
      if (!asked) return refuse(404, 'Not Found');
      // A passage of an answer is told by its question, and has no source.
      const made = {
        id: Math.max(0, ...highlights.map((highlight) => highlight.id)) + 1,
        item_id: null,
        ask_id: asked.id,
        source: null,
        title: asked.question,
        origin: 'Ask',
        note: '',
        created_at: ago(0),
        reply: null,
        unit: Number(body.unit),
        start: Number(body.start),
        end: Number(body.end),
        end_unit: (body.end_unit as number | null) ?? null,
        quote: String(body.quote),
        ...PLAIN,
      };
      highlights = [...highlights, made];
      return reply(201, told(made));
    }
    const [, digestOf, digestOn] =
      /^POST digests\/(daily|weekly)\/([\d-]+)\/highlights$/.exec(call) ?? [];
    if (digestOf && digestOn) {
      const made = {
        ...PLAIN,
        id: Math.max(0, ...highlights.map((highlight) => highlight.id)) + 1,
        ...{ item_id: null, ask_id: null, source: null, reply: null },
        ...{ title: 'Daily digest', origin: 'Digest', note: '', created_at: ago(0) },
        ...{ digest_id: digests[digestOf as 'daily' | 'weekly']?.id ?? null },
        ...{ digest_kind: digestOf as 'daily' | 'weekly', digest_day: digestOn },
        ...{ unit: Number(body.unit), start: Number(body.start), end: Number(body.end) },
        quote: String(body.quote),
      };
      highlights = [...highlights, made];
      return reply(201, told(made));
    }
    const [, bookId] = /^POST books\/(\d+)\/highlights$/.exec(call) ?? [];
    if (bookId) {
      const book = books.find(Number(bookId));
      const made = {
        ...PLAIN,
        ...{ id: Math.max(0, ...highlights.map((highlight) => highlight.id)) + 1 },
        ...{ reply: null, item_id: null, ask_id: null, source: null, icon: null, note: '' },
        ...{ title: book?.title ?? '', origin: book?.author ?? '', created_at: ago(0) },
        ...(body as Pick<Highlight, 'unit' | 'start' | 'end' | 'quote'>),
        ...{ book_id: Number(bookId), at: books.lettersAt(Number(body.unit)) + Number(body.start) },
      };
      highlights = [...highlights, made];
      return reply(201, told(made));
    }
    const [, verb, highlightId] = /^(PATCH|DELETE) highlights\/(\d+)$/.exec(call) ?? [];
    if (verb === 'DELETE') {
      highlights = highlights.filter((highlight) => highlight.id !== Number(highlightId));
      return reply(204);
    }
    if (verb === 'PATCH') {
      highlights = highlights.map((highlight) =>
        highlight.id === Number(highlightId)
          ? {
              ...highlight,
              ...(typeof body.note === 'string' && { note: body.note.trim() }),
              ...(body.colour ? { colour: body.colour as Highlight['colour'] } : {}),
            }
          : highlight,
      );
      return reply(
        200,
        highlights.find((highlight) => highlight.id === Number(highlightId)),
      );
    }
    if (call === 'GET ai/keys') {
      return reply(
        200,
        Object.entries(aiKeys).map(([provider, key]) => ({
          provider,
          tail: key?.tail ?? null,
          ok: key?.ok ?? false,
          models: key?.models ?? [],
        })),
      );
    }
    const [, keyCall, provider = ''] =
      /^(PUT|DELETE) ai\/keys\/(openai|anthropic)$/.exec(call) ?? [];
    if (keyCall === 'DELETE') {
      aiKeys[provider] = null;
      return reply(204);
    }
    if (keyCall === 'PUT') {
      const key = String(body.key).trim();
      if (key.length < 8) return refuse(422, 'That is too short to be an API key.');
      // Stands in for asking the provider: real keys are long.
      const ok = key.length >= 20;
      const saved = { tail: key.slice(-4), ok, models: ok ? (offered[provider] ?? []) : [] };
      aiKeys[provider] = saved;
      return reply(200, { provider, ...saved });
    }
    const spent = aiUsage.this.cost;
    const limitNow = () => ({
      limit: aiLimit,
      spent,
      paused: aiLimit !== null && spent >= aiLimit,
    });
    if (call === 'GET sources/newsletters') return reply(200, newsletters);
    const [, blocked] = /^PATCH sources\/newsletters\/senders\/(\d+)$/.exec(call) ?? [];
    const [, left] = /^POST sources\/newsletters\/senders\/(\d+)\/unsubscribe$/.exec(call) ?? [];
    if (blocked || left) {
      const senders = newsletters.senders.map((sender) =>
        sender.id !== Number(blocked || left)
          ? sender
          : left
            ? {
                ...sender,
                blocked: true,
                can_unsubscribe: false,
                unsubscribed_at: new Date(NOW).toISOString(),
              }
            : { ...sender, blocked: Boolean(body.blocked) },
      );
      newsletters = { ...newsletters, senders };
      return reply(200, newsletters);
    }
    if (call === 'GET sources/x') return reply(200, xState);
    if (call === 'PUT sources/x') {
      // Only the token's last four characters are ever told.
      xState = {
        connected: true,
        tail: String(body.token).slice(-4),
        synced_at: null,
        problem: '',
      };
      return reply(200, xState);
    }
    if (call === 'DELETE sources/x') {
      xState = { connected: false, tail: '', synced_at: null, problem: '' };
      return reply(200, xState);
    }
    if (call === 'GET watches') return reply(200, watchesTold());
    if (call === 'POST watches') {
      const name = String(body.name).trim();
      if (watches.some((watch) => watch.name.toLowerCase() === name.toLowerCase()))
        return refuse(422, 'There is already a watch for that.');
      const id = Math.max(0, ...watches.map((watch) => watch.id)) + 1;
      watches = [...watches, watching(id, name, String(body.kind), 0, null, [])];
      return reply(201, watchesTold());
    }
    const [, matchesOf] = /^GET watches\/(\d+)\/matches$/.exec(call) ?? [];
    if (matchesOf) {
      const watch = watches.find((one) => one.id === Number(matchesOf));
      if (!watch) return refuse(404, 'Not Found');
      const most = Number(new URL(request.url()).searchParams.get('limit') ?? 20);
      return reply(200, matchesOfWatch(watch).slice(0, most));
    }
    const [, watchVerb, watchId] = /^(PATCH|DELETE) watches\/(\d+)$/.exec(call) ?? [];
    if (watchVerb === 'PATCH') {
      if (
        body.name != null &&
        watches.some((w) => w.id !== Number(watchId) && w.name === body.name)
      )
        return refuse(422, 'There is already a watch for that.');
      // What is left out stays as it is.
      watches = watches.map((watch) =>
        watch.id === Number(watchId)
          ? {
              ...watch,
              name: typeof body.name === 'string' ? body.name : watch.name,
              on: body.on == null ? watch.on : Boolean(body.on),
              on_x: body.on_x == null ? watch.on_x : Boolean(body.on_x),
            }
          : watch,
      );
      return reply(200, watchesTold());
    }
    if (watchVerb === 'DELETE') {
      watches = watches.filter((watch) => watch.id !== Number(watchId));
      return reply(200, watchesTold());
    }
    const [, digestKind, digestDay, digestAgain] =
      /^(?:GET|POST) digests\/(daily|weekly)\/([\d-]+)(\/again)?$/.exec(call) ?? [];
    if (digestKind && digestDay) {
      const now = digests[digestKind as 'daily' | 'weekly'];
      const one = now?.day === digestDay ? now : earlier.get(`${digestKind} ${digestDay}`);
      if (!one) return refuse(404, 'Not Found');
      const waiting = { ...one, problem: '', again: false };
      // Tried again, it is being written in this answer and is there by the next.
      if (digestAgain) {
        earlier.set(`${digestKind} ${digestDay}`, {
          ...waiting,
          lead: 'Written on the second try.',
        });
        return reply(200, waiting);
      }
      return reply(200, one);
    }
    const digestsTold = () => ({
      on: digestsOn,
      ...digests,
      ...Object.fromEntries(
        (['daily', 'weekly'] as const).map((kind) => [
          `${kind}_days`,
          [
            ...(digests[kind] ? [digests[kind].day] : []),
            ...[...earlier.keys()].filter((k) => k.startsWith(kind)).map((k) => k.split(' ')[1]),
          ],
        ]),
      ),
    });
    if (call === 'GET digests') return reply(200, digestsTold());
    if (call === 'PUT digests/on') {
      digestsOn = Boolean(body.on);
      return reply(200, digestsTold());
    }
    if (call === 'GET asks') {
      const most = Number(new URL(request.url()).searchParams.get('limit') ?? 50);
      const told = asks.slice(-most).map((asked) => ({ ...asked }));
      // What is waiting moves on between two looks, as while the worker writes: first part
      // of the answer is there, then all of it with what it cites.
      const start = 'The stand-in server has no model.';
      asks = asks.map((asked) =>
        asked.status !== 'pending'
          ? asked
          : asked.answer === ''
            ? { ...asked, answer: start }
            : {
                ...asked,
                status: 'answered',
                answer: `${start} It was asked: ${asked.question} [1]`,
                cites: [SAMPLE_ASK.cites[0]].filter((cite) => cite !== undefined),
              },
      );
      return reply(200, told);
    }
    const [, talk] = /^DELETE asks\/(\d+)$/.exec(call) ?? [];
    if (talk) {
      // As the server does: the conversation that question is in, by its item or its follow-ups.
      const found = new Set([Number(talk)]);
      for (let grew = true; grew;) {
        grew = false;
        const mine = asks.filter((one) => found.has(one.id));
        for (const one of asks) {
          const joined =
            mine.some((m) => m.follows === one.id || one.follows === m.id) ||
            mine.some((m) => m.about !== null && m.about.item_id === one.about?.item_id);
          if (joined && !found.has(one.id)) {
            found.add(one.id);
            grew = true;
          }
        }
      }
      asks = asks.filter((one) => !found.has(one.id));
      highlights = highlights.filter((one) => one.ask_id === null || !found.has(one.ask_id));
      return reply(204);
    }
    if (call === 'POST asks') {
      const model = aiFeatures.find((choice) => choice.feature === 'ask');
      const usable = !!model?.provider && !!aiKeys[model.provider]?.ok;
      // What stops a question being put to a model is its answer at once, as on the server.
      const problem = limitNow().paused
        ? "AI is paused: this month's limit is reached. Raise it under AI, or wait for next month."
        : !usable
          ? 'No model is chosen for Ask. Choose one under AI.'
          : body.scope === 'item' && body.item_id == null
            ? 'Open an item first, then ask about it.'
            : '';
      const item =
        body.scope === 'item' ? items.find((one) => one.id === Number(body.item_id)) : undefined;
      // A follow-up, or one more question about an item that has been asked about before.
      const earlier =
        asks.find((one) => one.id === Number(body.follows)) ??
        (item && asks.findLast((one) => one.about?.item_id === item.id));
      const asked = {
        ...SAMPLE_ASK,
        id: Math.max(0, ...asks.map((one) => one.id)) + 1,
        question: String(body.question),
        // A follow-up is asked of what the question it follows was.
        scope: earlier?.scope ?? String(body.scope),
        named:
          earlier?.named ??
          (body.scope === 'tag'
            ? String(body.tag)
            : (feeds.find((f) => f.id === body.feed_id)?.title ?? '')),
        follows: earlier?.id ?? null,
        about: earlier
          ? earlier.about
          : item
            ? {
                item_id: item.id,
                source: item.source,
                title: item.title,
                origin: item.origin,
                icon: iconOf(item.source, item.feed),
                quote: '',
                reply: null,
                who: '',
              }
            : null,
        status: problem ? 'failed' : 'pending',
        answer: '',
        problem,
        cites: [] as typeof SAMPLE_ASK.cites,
        asked_at: ago(0),
      };
      asks = [...asks, asked];
      return reply(201, asked);
    }
    if (call === 'GET ai/limit') return reply(200, limitNow());
    if (call === 'PUT ai/limit') {
      aiLimit = body.limit === null ? null : Number(body.limit);
      return reply(200, limitNow());
    }
    if (call === 'GET ai/prices') return reply(200, aiPrices);
    if (call === 'PUT ai/prices') {
      const price = body as (typeof aiPrices)[number];
      const other = (p: typeof price) => p.provider !== price.provider || p.model !== price.model;
      aiPrices = [...aiPrices.filter(other), price];
      return reply(200, price);
    }
    if (call === 'GET activity') {
      const show = new URL(request.url()).searchParams.get('show') ?? 'all';
      if (activity === 'failing') return refuse(500, 'Something went wrong.');
      const lines = activity === 'empty' ? [] : logged;
      return reply(
        200,
        lines
          .filter(
            (line) =>
              show === 'all' ||
              (show === 'problems' && line.problem !== '') ||
              (show === 'x' && line.source === 'X') ||
              (show === 'ai' && line.source === 'AI'),
          )
          .slice(0, Number(new URL(request.url()).searchParams.get('limit') ?? 300)),
      );
    }
    if (call === 'GET ai/usage') {
      const last = new URL(request.url()).searchParams.get('period') === 'last';
      return reply(200, last ? aiUsage.last : aiUsage.this);
    }
    if (call === 'GET ai/features') return reply(200, aiFeatures);
    const [, feature] = /^PUT ai\/features\/(digest|ask|watch)$/.exec(call) ?? [];
    if (feature) {
      const provider = String(body.provider);
      const model = String(body.model);
      if (!aiKeys[provider]?.models.includes(model)) {
        return refuse(422, 'That provider does not list that model for your key.');
      }
      const made = { feature, provider, model };
      aiFeatures = aiFeatures.map((choice) => (choice.feature === feature ? made : choice));
      return reply(200, made);
    }
    if (call === 'GET sources/youtube') return reply(200, youtube);
    if (call === 'PUT sources/youtube/credentials') {
      if (String(body.client_id).length < 10 || String(body.client_secret).length < 10) {
        return refuse(422, 'That is too short to be a client ID and secret.');
      }
      youtube = { ...youtube, configured: true, connected: false, account: '', problem: '' };
      return reply(200, youtube);
    }
    if (call === 'DELETE sources/youtube') {
      youtube = { ...youtube, connected: false, account: '', synced_at: null, problem: '' };
      return reply(200, youtube);
    }
    if (call === 'GET sources/checks') {
      // What was being checked is done by the next look.
      const now = checking;
      checking = [];
      return reply(200, { checking: now });
    }
    const [, toCheck] = /^POST sources\/(HN|YT|RSS|NL)\/check$/.exec(call) ?? [];
    if (toCheck) {
      if (checkedNow.has(toCheck))
        return refuse(429, 'Checked a moment ago. It can be checked again in 5 min.');
      checkedNow.add(toCheck);
      checking = [toCheck];
      return reply(200, { checking });
    }
    if (call === 'GET sources/hacker-news') return reply(200, hackerNews);
    if (call === 'PUT sources/hacker-news') {
      hackerNews = { ...hackerNews, enabled: Boolean(body.enabled) };
      return reply(200, hackerNews);
    }
    if (call === 'GET feeds') return reply(200, listed());
    const [, gone] = /^DELETE feeds\/(\d+)$/.exec(call) ?? [];
    if (gone) {
      const id = Number(gone);
      feeds.splice(0, feeds.length, ...feeds.filter((f) => f.id !== id));
      const stay = items.filter((item) => item.feed !== id || isKept(item));
      for (const item of stay) if (item.feed === id) item.feed = null;
      items.splice(0, items.length, ...stay);
      return reply(204);
    }
    if (call === 'GET suggestions') return reply(200, suggested());
    if (call === 'PUT suggestions/passed') {
      if (body.passed) passed.add(String(body.host));
      else passed.delete(String(body.host));
      return reply(200, suggested());
    }
    if (call === 'POST suggestions/search') {
      // Any topic finds the same two feeds; "nothing" finds none, and "broken" is refused.
      if (body.q === 'broken') return refuse(422, 'Feedly sent something Munim could not read.');
      return reply(200, body.q === 'nothing' ? [] : FOUND_SITES);
    }
    if (call === 'POST feeds') {
      const url = String(body.url);
      if (feeds.some((f) => f.url === url)) return refuse(409, 'That feed is already here.');
      // A site's own address is followed by the feed its page names, if it names one.
      const named = url === 'https://essays.example';
      if (!url.endsWith('.xml') && !named)
        return refuse(422, 'That address is not an RSS or Atom feed.');
      if (named) followed.add(new URL(url).hostname);
      const id = 100 + feeds.length;
      feeds.push({
        id,
        title: 'Example Feed',
        url,
        problem: '',
        fetched_at: new Date(NOW).toISOString(),
      });
      items.push({
        ...items[0],
        id: 1000 + items.length,
        source: 'RSS',
        title: 'The first example',
        origin: 'Example Feed',
        sub: '',
        replies: 0,
        hoursAgo: 1,
        minutes: 3,
        unread: true,
        saved: false,
        later: false,
        savedAt: null,
        laterAt: null,
        media: null,
        feed: id,
        paragraphs: ['An article from the new feed.'],
        comments: [],
      });
      return reply(
        201,
        listed().find((f) => f.id === id),
      );
    }
    const [, removed] = /^DELETE items\/(\d+)$/.exec(call) ?? [];
    if (removed) {
      items.splice(0, items.length, ...items.filter((item) => item.id !== Number(removed)));
      return reply(204);
    }
    const [, inItem, nth] = /^PATCH items\/(\d+)\/replies\/(\d+)$/.exec(call) ?? [];
    if (inItem && nth) {
      if (body.folded) folded.add(`${inItem} ${nth}`);
      else folded.delete(`${inItem} ${nth}`);
      return reply(204);
    }
    if (call === 'POST items/read') {
      // Many at once: the ones named, or a whole list. It says which it changed.
      const { ids, source, feed, read } = body as {
        ids?: number[];
        source?: string;
        feed?: number;
        read: boolean;
      };
      const marked = items.filter(
        (item) =>
          item.unread === read &&
          (!ids || ids.includes(item.id)) &&
          (!source || item.source === source) &&
          (feed == null || item.feed === feed),
      );
      for (const item of marked) item.unread = !read;
      return reply(200, { ids: marked.map((item) => item.id) });
    }
    if (/^(GET|POST|DELETE) worth$/.test(call)) {
      const asked = new URL(request.url()).searchParams;
      const id = Number(body.item_id ?? asked.get('item_id'));
      const key = (body.url as string | undefined) ?? asked.get('url') ?? String(id);
      const item = items.find((one) => one.id === id);
      const was = worths.get(key);
      const base = { words: 1640, tokens: 2200, problem: '', needs: '', verdict: '', lead: '' };
      const none = { why: '', partly: 0, strip: [], marks: [] };
      if (request.method() === 'POST') {
        const model = aiFeatures.find((choice) => choice.feature === 'worth')?.model;
        if (!model) {
          return reply(200, {
            ...base,
            ...none,
            status: 'failed',
            needs: 'model',
            problem: 'Choose one for Worth reading under AI.',
          });
        }
        if (was !== 'done') worths.set(key, 'asked');
      } else if (request.method() === 'DELETE') worths.delete(key);
      // One asked is being read until a test lets the model answer.
      else if (was === 'asked' && !reading) worths.set(key, 'done');
      const status = item?.source === 'X' ? 'none' : (worths.get(key) ?? 'ready');
      if (status !== 'done') return reply(200, { ...base, ...none, status });
      return reply(200, { ...base, status, ...JUDGED });
    }
    const [, checkedIn] = /^(?:GET|POST) items\/(\d+)\/facts$/.exec(call) ?? [];
    if (checkedIn) {
      const id = Number(checkedIn);
      const held = facts.get(id) ?? [];
      if (request.method() === 'GET') {
        for (const fact of held)
          if (fact.status === 'asked' && !reading)
            Object.assign(fact, fact.kind === 'explain' ? plainly(fact) : FOUND);
        return reply(200, held);
      }
      const none = { says: '', why: '', verdict: '', sources: [], terms: [], needs: '' };
      const place = { id: 0, ...none, ...body };
      const explains = body.kind === 'explain';
      const was = held.find(
        (one) => one.kind === body.kind && one.level === body.level && one.quote === body.quote,
      );
      if (was) return reply(200, was);
      if (!aiFeatures.find((choice) => choice.feature === body.kind)?.model) {
        const problem = `Choose one for ${explains ? 'Explain' : 'Fact check'} under AI.`;
        return reply(200, { ...place, status: 'failed', needs: 'model', problem });
      }
      const sources = explains
        ? []
        : FOUND.sources.slice(0, 1).map((source) => ({ ...source, says: '' }));
      const fact = { ...place, id: held.length + 1, status: 'asked', problem: '', sources };
      facts.set(id, [...held, fact]);
      return reply(200, fact);
    }
    const [, unchecked] = /^DELETE facts\/(\d+)$/.exec(call) ?? [];
    if (unchecked) {
      for (const [id, held] of facts)
        facts.set(
          id,
          held.filter((fact) => fact.id !== Number(unchecked) || fact.status !== 'asked'),
        );
      return reply(204);
    }
    if (call === 'POST pages/preview') {
      const url = String(body.url);
      if (url.endsWith('.pdf')) return refuse(422, 'That address is not a web page.');
      return reply(200, {
        page: {
          href: url,
          title: 'What a week view is for',
          site: new URL(url).hostname,
          blocks: [
            {
              type: 'paragraph',
              spans: [{ text: 'A week view answers one question.', marks: [] }],
            },
            { type: 'heading', level: 2, spans: [{ text: 'What it leaves out', marks: [] }] },
            {
              type: 'paragraph',
              spans: [
                { text: 'Everything else, as ', marks: [] },
                { text: 'the first note', marks: [], href: 'https://fieldnotes.example/first' },
                { text: ' said.', marks: [] },
              ],
            },
          ],
        },
        words: 1840,
        minutes: 8,
        icon: '/api/pages/icon',
      });
    }
    if (call === 'POST pages') {
      const url = String(body.url);
      if (url.endsWith('.pdf')) return refuse(422, 'That address is not a web page.');
      const saved = body.to === 'saved';
      const page = {
        ...items[0],
        id: 1000 + items.length,
        source: 'WEB' as const,
        title: 'A saved example page',
        origin: new URL(url).hostname,
        sub: '',
        replies: 0,
        hoursAgo: 1,
        minutes: 4,
        unread: true,
        saved,
        later: !saved,
        savedAt: saved ? new Date(NOW).toISOString() : null,
        laterAt: saved ? null : new Date(NOW).toISOString(),
        media: null,
        feed: null,
        paragraphs: ['The text of the saved page.'],
        comments: [],
      };
      items.push(page);
      return reply(201, row(page));
    }
    if (call === 'GET items') {
      const query = new URL(request.url()).searchParams;
      const show = query.get('show') ?? 'all';
      const q = (query.get('q') ?? '').trim().toLowerCase();
      // Where a search matched in an item's text or replies, as the server says it. Only a
      // test that asks for it has the search look there: the others search titles.
      const inText = (item: Stored) => {
        if (!q || !deep || item.title.toLowerCase().includes(q)) return null;
        const places = [
          ...item.paragraphs.map((said) => ({ said, reply: false })),
          ...item.comments.map((comment) => ({ said: comment.text, reply: true })),
        ];
        const place = places.find(({ said }) => said.toLowerCase().includes(q));
        if (!place) return null;
        const start = place.said.toLowerCase().indexOf(q);
        return { text: place.said, start, end: start + q.length, reply: place.reply };
      };
      const began = (item: Stored) => {
        const at = progress.get(item.id) ?? 0;
        return at > 0.02 && at < 0.98;
      };
      const wanted = items
        .filter(
          (item) =>
            !muterOf(item) &&
            (show !== 'unread' || item.unread) &&
            (show !== 'saved' || item.savedAt) &&
            (show !== 'later' || item.laterAt) &&
            (!['started', 'begun'].includes(show) || began(item)) &&
            (!query.get('source') || item.source === query.get('source')) &&
            (!query.get('feed') || item.feed === Number(query.get('feed'))) &&
            (!query.get('tag') || itemTags.get(item.id)?.includes(query.get('tag') ?? '')) &&
            (!q || (item.title + item.origin).toLowerCase().includes(q) || inText(item)),
        )
        .sort((a, b) => a.hoursAgo - b.hoursAgo);
      if (show === 'saved') wanted.sort(newest('savedAt'));
      if (show === 'later') wanted.sort(newest('laterAt'));
      if (show === 'started') {
        wanted.sort((a, b) => (progress.get(b.id) ?? 0) - (progress.get(a.id) ?? 0));
      }
      const most = Number(query.get('limit') ?? 200);
      // The Stream and Today: each story once.
      const stream =
        show === 'all' && !q && !['source', 'feed', 'tag'].some((name) => query.get(name));
      return reply(
        200,
        wanted
          .filter((item) => !stream || !copies().includes(item))
          .slice(0, most)
          .map((item) => ({
            ...row(item),
            match: inText(item),
            also: stream ? places(item.id) : null,
          })),
      );
    }
    if (call === 'GET mutes') {
      const hidden = items.filter((item) => muterOf(item));
      return reply(200, {
        mutes: mutes.map(muteTold),
        week: hidden.length,
        lately: hidden.map((item) => ({
          id: item.id,
          source: item.source,
          title: item.title,
          icon: iconOf(item.source, item.feed),
          by: muterOf(item)?.name,
        })),
      });
    }
    if (call === 'GET mutes/trial') {
      const asked = new URL(request.url()).searchParams;
      const mute = { kind: asked.get('kind') ?? '', name: asked.get('name') ?? '' };
      if (mute.kind === 'site' && !mute.name.includes('.'))
        return refuse(422, "Type a site's address, such as example.com.");
      return reply(200, { week: items.filter((item) => hidesOf(mute, item)).length });
    }
    if (call === 'POST mutes') {
      const name = String(body.name);
      if (mutes.some((mute) => mute.name === name && mute.kind === body.kind))
        return refuse(409, `${name} is already muted.`);
      const mute = { id: Date.now(), kind: String(body.kind), name };
      mutes = [mute, ...mutes];
      return reply(201, muteTold(mute));
    }
    const [, unmute] = /^DELETE mutes\/(\d+)$/.exec(call) ?? [];
    if (unmute) {
      mutes = mutes.filter((mute) => mute.id !== Number(unmute));
      return reply(204);
    }
    if (call === 'GET notifications') return reply(200, notifications());
    if (call === 'PATCH notifications') {
      Object.assign(notify, body);
      return reply(200, notifications());
    }
    if (call === 'PUT notifications/rule') {
      const key = `${String(body.group)}/${String(body.which)}`;
      if (typeof body.how === 'string') notifyRules.set(key, body.how);
      else notifyRules.delete(key);
      return reply(200, notifications());
    }
    if (call === 'POST notifications/test') return reply(204);
    if (call === 'GET tags') {
      const names = [...new Set([...itemTags.values(), ...highlightTags.values()].flat())].sort();
      const having = (tags: Map<number, string[]>, name: string) =>
        [...tags.values()].filter((own) => own.includes(name)).length;
      return reply(
        200,
        names.map((name) => ({
          name,
          items: having(itemTags, name),
          highlights: having(highlightTags, name),
        })),
      );
    }
    const tagging = /^PUT (items|highlights)\/(\d+)\/tags$/.exec(call);
    if (tagging) {
      const id = Number(tagging[2]);
      if (tagging[1] === 'items') {
        const item = items.find((one) => one.id === id);
        if (!item) return refuse(404, 'Not found');
        itemTags.set(id, tidy(body.tags));
        return reply(200, row(item));
      }
      const highlight = highlights.find((one) => one.id === id);
      if (!highlight) return refuse(404, 'Not found');
      highlightTags.set(id, tidy(body.tags));
      return reply(200, told(highlight));
    }
    if (call === 'GET counts') {
      const sources = Object.fromEntries(
        ['X', 'HN', 'YT', 'RSS', 'WEB', 'NL'].map((code) => [
          code,
          items.filter((item) => item.source === code).length,
        ]),
      );
      return reply(200, {
        stream: items.length,
        later: items.filter((item) => item.laterAt).length,
        saved: items.filter((item) => item.savedAt).length,
        highlights: highlights.filter((one) => one.book_id === null).length,
        book_highlights: highlights.filter((one) => one.book_id !== null).length,
        watches: watches.reduce((n, watch) => n + (watch.on ? watch.week : 0), 0),
        sources,
        fresh: Object.fromEntries(
          Object.keys(sources).map((code) => [
            code,
            items.filter((item) => item.source === code && item.hoursAgo < 24).length,
          ]),
        ),
        problems,
        books: books.count(),
        begun: items.filter((item) => {
          const at = progress.get(item.id) ?? 0;
          return at > 0.02 && at < 0.98;
        }).length,
      });
    }
    const [, iconLink] = /^GET items\/\d+\/links\/(\d+)\/icon$/.exec(call) ?? [];
    if (iconLink) {
      const body = feedIcon(Number(iconLink));
      return route.fulfill({ status: 200, contentType: 'image/svg+xml', body });
    }
    const [, iconSource] = /^GET sources\/(HN|YT)\/icon$/.exec(call) ?? [];
    const [, iconFeed] = /^GET feeds\/(\d+)\/icon$/.exec(call) ?? [];
    if (iconSource || iconFeed) {
      // One feed stands for a site with no icon: its rows show the RSS mark instead.
      if (iconFeed === String(NO_ICON_FEED)) return refuse(404, 'No icon');
      const body =
        iconSource === 'HN' ? HN_ICON : iconSource === 'YT' ? YT_ICON : feedIcon(Number(iconFeed));
      return route.fulfill({ status: 200, contentType: 'image/svg+xml', body });
    }
    if (/^GET items\/\d+\/images\/0$/.test(call)) {
      return route.fulfill({ status: 200, contentType: 'image/png', body: SAMPLE_PNG });
    }
    if (/^GET items\/\d+\/images\/\d+$/.test(call)) return refuse(404, 'Not Found');
    const oneItem = /^(GET|PATCH|POST) items\/(\d+)(\/transcript)?$/.exec(call);
    if (oneItem && (oneItem[1] === 'POST') === !!oneItem[3]) {
      const item = items.find((candidate) => candidate.id === Number(oneItem[2]));
      if (!item) return refuse(404, 'Not Found');
      // A transcript asked for is on its way in this answer, and has come by the next.
      if (oneItem[1] === 'POST') transcripts.set(item.id, 'asked');
      else if (oneItem[1] === 'GET' && transcripts.get(item.id) === 'asked') {
        transcripts.set(item.id, 'kept');
        fetched.add(item.id);
      }
      if (oneItem[1] === 'PATCH') {
        if (typeof body.read === 'boolean') item.unread = !body.read;
        // Read once: a story's copies are read with it.
        if (body.read && item.source !== 'NL' && story.includes(item.id)) {
          for (const one of storied()) if (one.source !== 'NL') one.unread = false;
        }
        if (body.unmuted === true) unmuted.add(item.id);
        if (body.unmuted === false) unmuted.delete(item.id);
        if (typeof body.progress === 'number') progress.set(item.id, body.progress);
        // As on the server: asking for what is already so keeps the first time.
        if (typeof body.saved === 'boolean' && body.saved !== !!item.savedAt) {
          item.savedAt = body.saved ? ago(0) : null;
        }
        if (typeof body.later === 'boolean' && body.later !== !!item.laterAt) {
          item.laterAt = body.later ? ago(0) : null;
        }
        return reply(200, row(item));
      }
      return reply(200, {
        ...row(item),
        url: `https://example.com/items/${String(item.id)}`,
        blocks: [
          // A YouTube video can be played where it is; its still comes through this server.
          ...(item.source === 'YT'
            ? [
                {
                  type: 'video',
                  src: `/api/items/${String(item.id)}/images/0`,
                  alt: item.title,
                  video: 'munimsample',
                },
              ]
            : []),
          ...(item.id === described
            ? describedBlocks
            : item.id === chaptered
              ? chapteredBlocks
              : item.id === tabled
                ? tabledBlocks
                : item.id === footnoted
                  ? footnotedBlocks
                  : item.title === RICH_TITLE
                    ? richBlocks(item.id)
                    : item.paragraphs.map(paragraph)),
          // A post with a linked page links to it in its own text, as a Hacker News story does.
          ...(item.id === paged || item.id === fetching
            ? [
                {
                  type: 'paragraph',
                  spans: [
                    text('https://lowtech.example/a-year', {
                      href: 'https://lowtech.example/a-year',
                    }),
                  ],
                },
              ]
            : []),
          ...(item.id === coded ? [PYTHON] : []),
          ...(fetched.has(item.id) ? describedBlocks.slice(2) : []),
        ],
        comments: item.comments.map(({ text: said, ...comment }, n) => ({
          ...comment,
          blocks: [paragraph(said)],
          folded: folded.has(`${String(item.id)} ${String(n)}`),
        })),
        highlights: highlights.filter((highlight) => highlight.item_id === item.id),
        links:
          item.title === RICH_TITLE
            ? richLinks(item.id)
            : item.id === paged || item.id === fetching
              ? // As the real server does: every address the text links to is listed.
                [
                  {
                    href: 'https://lowtech.example/a-year',
                    title: '',
                    icon: `/api/items/${String(item.id)}/links/0/icon`,
                  },
                ]
              : [],
        links_pending: false,
        also: places(item.id),
        pages:
          item.id === paged
            ? [
                {
                  href: 'https://lowtech.example/a-year',
                  title: 'A year of running my own feed reader',
                  site: 'lowtech.example',
                  blocks: [
                    paragraph(
                      'Twelve months ago I moved every feed I follow onto one small server.',
                    ),
                    paragraph('I expected to spend my weekends repairing it, and did not.'),
                    paragraph('Two feeds changed their address without a redirect.'),
                    paragraph('One publisher began sending only the first paragraph.'),
                    paragraph('The whole of my upkeep is two commands on the first Sunday.'),
                    paragraph('A reader you run yourself fails quietly, which I can live with.'),
                  ],
                },
              ]
            : [],
        pages_pending: item.id === fetching ? 1 : 0,
        contents: item.id === chaptered ? CONTENTS : [],
        described: item.id === described ? 2 : 0,
        // A video's transcript: as a test said or as asking for it left it. Otherwise it is
        // taken to be there already, so that every other video's screen is as it was.
        transcript: item.source === 'YT' ? (transcripts.get(item.id) ?? 'kept') : null,
        transcript_why: transcripts.get(item.id) === 'missing' ? (whys.get(item.id) ?? null) : null,
        // The real server knows other forms of a word; here each word stands for itself.
        found: (
          (new URL(request.url()).searchParams.get('q') ?? '')
            .toLowerCase()
            .match(/[\p{L}\p{N}]+/gu) ?? []
        ).map((word) => [word]),
      });
    }
    if (call === 'POST delete-all') {
      // By email it is confirmed with the code mailed for it; otherwise with the passphrase.
      if (body.code !== undefined) {
        if (body.code !== GOOD_CODE) return refuse(403, 'That code is not right.');
      } else if (await refused(body.passphrase, 403)) return;
      items.splice(0, items.length);
      feeds.splice(0, feeds.length);
      highlights = [];
      for (const provider of Object.keys(aiKeys)) aiKeys[provider] = null;
      aiFeatures = aiFeatures.map(({ feature }) => ({ feature, ...none }));
      aiPrices = [];
      aiUsage = { this: { rows: [], cost: 0 }, last: { rows: [], cost: 0 } };
      asks = [];
      digests = { daily: null, weekly: null };
      watches = [];
      hackerNews = { enabled: false, synced_at: null, problem: '' };
      youtube = {
        ...youtube,
        configured: false,
        connected: false,
        account: '',
        synced_at: null,
      };
      return reply(204);
    }
    if (call === 'POST passphrase') {
      if (await refused(body.current, 403)) return;
      if (tooShort(body.new)) return refuse(422, 'Use at least 12 characters.');
      passphrase = body.new as string;
      devices = devices.filter((d) => d.current);
      return reply(204);
    }
    const revoke = /^DELETE devices\/(\d+)$/.exec(call);
    if (revoke) {
      devices = devices.filter((d) => d.id !== Number(revoke[1]));
      return reply(204);
    }
    return refuse(404, 'Not found');
  });

  return {
    /** The owner's books, none until a test fills the shelf. */
    books,
    /** A search looks inside text and replies, and says where it matched. */
    searchesText() {
      deep = true;
    },
    /** The stream holds this many older items besides its own, to be longer than a page. */
    hasOlder(count: number) {
      const last = items.at(-1);
      if (!last) return;
      for (let n = 0; n < count; n++) {
        items.push({
          ...last,
          id: 5000 + n,
          title: `An older item, number ${String(n + 1)}`,
          hoursAgo: 100 + n,
          unread: false,
        });
      }
    },
    /** Those older items are all saved, on Read later and tagged "old". */
    keepsOlder() {
      for (const item of items.filter((one) => one.id >= 5000)) {
        item.savedAt = item.laterAt = ago(item.hoursAgo * HOUR);
        itemTags.set(item.id, ['old']);
      }
    },
    /** A new item arrives at the top of the stream, as one does when a source is checked. */
    arrives(title: string, source = items[0]?.source ?? 'HN') {
      const first = items[0];
      if (first) items.unshift({ ...first, id: 9000 + items.length, title, hoursAgo: 0, source });
    },
    /** Pages were saved from two sites that are not followed, so both are suggested. */
    hasSuggestions() {
      suggesting = true;
    },
    /** What is read says how it begins in its row, as the real server's does. */
    hasOpenings() {
      openings = true;
    },
    /** Where a video's transcript stands when it is opened. */
    transcriptIs(
      id: number,
      state: 'kept' | 'missing' | 'asked' | 'empty' | 'failed',
      why?: { head: string; text: string; judged: boolean },
    ) {
      transcripts.set(id, state);
      if (why) whys.set(id, why);
    },
    /** A video has a long description (two blocks of it) and a transcript after it. */
    /** An item's text is long, under four headings, one of them a section of the first. */
    hasChapters(id: number) {
      chaptered = id;
    },
    /** An item's text has a piece of code in it, coloured as the server colours Python. */
    hasCode(id: number) {
      coded = id;
    },
    /** These items were asked about before, and this is what was said. */
    hasVerdicts(said: Record<number, string>) {
      for (const [id, verdict] of Object.entries(said)) verdicts.set(Number(id), verdict);
    },
    /** No model is chosen for a feature. */
    discover,
    hasNoModel(feature: string) {
      aiFeatures = aiFeatures.map((choice) =>
        choice.feature === feature ? { feature, ...none } : choice,
      );
    },
    /** The model asked whether something is worth reading, or right, has not answered yet. */
    isStillReading(still: boolean) {
      reading = still;
    },
    /** A post's linked page is still being fetched. */
    isFetchingLinkedPage(id: number | undefined) {
      fetching = id;
    },
    /** Gives a post a page it links to, with its article. */
    hasLinkedPage(id: number) {
      paged = id;
    },
    hasLongDescription(id: number) {
      described = id;
    },
    /** The owner has tagged an item, and the highlight a quotation begins, already. */
    hasTags(item: number, tags: string[], quote = '') {
      itemTags.set(item, tags);
      const marked = highlights.find((one) => quote && one.quote.startsWith(quote));
      if (marked) highlightTags.set(marked.id, tags);
    },
    /** What an iPad's Pencil made: marks and notes of every kind in an item with pictures, and
     * a line under some words of the day's digest. */
    hasPencilMarks(id: number) {
      const item = items.find((one) => one.id === id);
      const ink = {
        width: 260,
        height: 92,
        lines: [
          [12, 40, 18, 20, 26, 44, 34, 22, 40, 44],
          [52, 32, 60, 28, 64, 40, 54, 44, 52, 34],
          [76, 44, 78, 30, 88, 30, 90, 44, 100, 40],
        ],
        tidy: 'off' as const,
      };
      const of = { reply: null, ask_id: null, start: 0, end: 0, unit: 0 };
      const made = (more: Partial<Highlight> & { quote: string }) => ({
        ...PLAIN,
        ...of,
        note: '',
        ...{ source: item?.source ?? null, title: item?.title ?? '', origin: item?.origin ?? '' },
        ...{ item_id: id as number | null, created_at: ago(0) },
        ...more,
        id: Math.max(0, ...highlights.map((highlight) => highlight.id)) + 1,
      });
      const add = (more: Parameters<typeof made>[0]) => {
        highlights = [...highlights, made(more)];
      };
      add({ quote: 'The next thing, with a countdown', kind: 'underline' });
      add({
        ...{ quote: 'a list with opinions', kind: 'circle' },
        ...{ note: 'Put this on the wall', how: 'written', ink },
      });
      add({
        ...{ quote: 'Take the opinions away and the list is enough.', kind: 'bar' },
        ...{ note: 'Try a week with only the list.', how: 'spoken' },
      });
      add({
        ...{ quote: '', kind: 'picture', unit: 0, end: 1, note: 'Too much here', how: 'typed' },
        picture: `/api/items/${String(id)}/images/0`,
        strokes: [
          {
            points: [0.2, 0.3, 0.5, 0.15, 0.7, 0.4, 0.45, 0.6, 0.2, 0.32],
            start: 0,
            end: 0,
            lines: 0,
            broad: false,
          },
        ],
      });
      add({
        ...{ quote: 'The busiest discussion', kind: 'underline', item_id: null, source: null },
        ...{ title: 'Daily digest', origin: 'Digest', note: 'Read tonight' },
        ...{ digest_id: 1, digest_kind: 'daily', digest_day: day(0) },
      });
    },
    /** An item's text has a table of six columns in it, wider than a narrow pane. */
    hasTable(id: number) {
      tabled = id;
    },
    /** An item's text is a long essay with a footnote: its mark and the way back are links
     * within the page, as the server sends them (`to` is the unit each leads to). */
    hasFootnote(id: number) {
      footnoted = id;
    },
    /** These items are one story, the first leading it. */
    oneStory(...ids: number[]) {
      story = ids;
    },
    /** The owner has read this far down an item, from 0 to 1. */
    readSoFar(id: number, at: number) {
      progress.set(id, at);
    },
    /** Digests of the nine days before today; the one of two days ago could not be written. */
    hasEarlierDigests() {
      for (let n = 1; n < 10; n++) {
        const failed = n === 2;
        earlier.set(`daily ${day(n)}`, {
          id: n + 2,
          kind: 'daily',
          day: day(n),
          lead: failed ? '' : `What came in ${String(n)} days ago.`,
          sections: [],
          problem: failed ? 'The model did not answer.' : '',
          again: failed,
          written_at: ago(n * 24 * HOUR),
        });
      }
    },
    /** Some sources' latest look went wrong. */
    hasProblems(count: number) {
      problems = count;
    },
    /** The activity log is this many lines longer. */
    hasLongLog(count: number) {
      for (let n = 0; n < count; n++) logged.push(line(100 + n, 'RSS', '12 feeds', 0));
    },
    /** The activity log with nothing in it yet, or one that cannot be read. */
    activityIs(now: 'logged' | 'empty' | 'failing') {
      activity = now;
    },
    /** The wait after too many wrong passphrases is over. */
    waitIsOver() {
      wrong = 0;
    },
    /** YouTube as on a new install (nothing set up), or as left by a sign-in that failed. */
    youtubeFresh(problem = '') {
      youtube = {
        ...youtube,
        configured: problem !== '',
        connected: false,
        account: '',
        synced_at: null,
        problem,
      };
    },
    /** The server locks the session, as it does when the owner has been idle too long. */
    lockNow() {
      state = 'locked';
    },
  };
}
