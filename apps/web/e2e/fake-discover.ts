import type { Discovery, Piece } from '../src/api/client';
import type { Call } from './fake-books';

/** The stand-in's Discover: one look finds four pieces, a second adds one, and `holds` keeps it
 * looking. It is in step with `reader/discover_api.py`. */
export function fakeDiscover(now: number, hasModel: () => boolean) {
  const piece = (n: number, title: string, more: Partial<Piece> = {}): Piece => ({
    url: `https://almanac.example/${String(n)}`,
    title,
    site: 'Almanac Review',
    minutes: 6 + n,
    date: '2023-05-04',
    picture: null,
    feed: '',
    group: 'start',
    asked: '',
    why: 'The clearest short account, and it says where it is unsure.',
    item_id: null,
    ...more,
  });
  const FIRST = [
    piece(1, 'The hour that changed length'),
    piece(2, 'A clock made of water', { feed: 'https://almanac.example/feed.xml' }),
    piece(3, 'Bells, not dials: the day in a monastery', { group: 'deeper', minutes: 31 }),
    piece(4, 'We overrate how vague the past was', { group: 'other', date: '' }),
  ];
  let all: Discovery[] = [];
  let holds = false;
  let nothing = false;

  const finish = (one: Discovery) => {
    if (one.status !== 'asked' || holds) return;
    const again = one.pieces.length > 0;
    Object.assign(one, {
      status: 'done',
      steps: [],
      looked: one.looked + 14,
      lead: nothing
        ? ''
        : 'Writers agree on the tools, and differ on how exact people wanted to be.',
      left: [
        { url: 'https://shop.example/', title: 'Sundials for sale', why: 'A shop.' },
        {
          url: 'https://closed.example/',
          title: 'closed.example',
          why: 'The page’s server answered 403.',
        },
      ],
      pieces: nothing
        ? []
        : again
          ? [piece(5, 'Rebuilding a water clock', { group: 'more', asked: 'Newer' }), ...one.pieces]
          : FIRST,
    } satisfies Partial<Discovery>);
  };
  const looking = (one: Discovery) =>
    Object.assign(one, {
      status: 'asked',
      steps: [
        { did: 'searched', what: 'timekeeping before clocks' },
        { did: 'opened', what: 'The hour that changed length' },
        { did: 'left', what: 'closed.example' },
      ],
    } satisfies Partial<Discovery>);

  const handle: Call = (call, path, body) => {
    if (call === 'GET discoveries') {
      const earlier = all.map((one) => ({
        id: one.id,
        question: one.question,
        pieces: one.pieces.length,
        looking: one.status === 'asked',
        keep: one.keep,
        asked_at: one.asked_at,
      }));
      const ideas = [{ why: 'Your tag “self-hosting”', question: 'self-hosting' }];
      return { status: 200, data: { earlier, ideas } };
    }
    if (call === 'POST discoveries') {
      const one: Discovery = {
        id: 0,
        kinds: [],
        since: 'any',
        level: 'new',
        size: 'few',
        ...(body as { question: string }),
        status: 'failed',
        steps: [],
        lead: '',
        pieces: [],
        left: [],
        looked: 0,
        keep: false,
        asked_at: new Date(now).toISOString(),
        problem: 'Choose one for Discover under AI.',
        needs: 'model',
      };
      if (!hasModel()) return { status: 200, data: one };
      Object.assign(one, { id: all.length + 1, problem: '', needs: '' });
      all = [looking(one), ...all];
      return { status: 200, data: one };
    }
    const [, id, what] = /^discoveries\/(\d+)(?:\/(\w+))?$/.exec(path) ?? [];
    const one = all.find((held) => held.id === Number(id));
    if (!one) return undefined;
    if (what === 'again') return { status: 200, data: looking(one) };
    if (what === 'stop') {
      if (one.pieces.length) return { status: 200, data: Object.assign(one, { status: 'done' }) };
      all = all.filter((held) => held !== one);
      return { status: 204 };
    }
    if (call.startsWith('DELETE')) {
      all = all.filter((held) => held !== one);
      return { status: 204 };
    }
    if (call.startsWith('PATCH')) {
      const patch = body as { keep?: boolean; gone?: string; back?: string };
      if (patch.keep !== undefined) one.keep = patch.keep;
      if (patch.gone) one.pieces = one.pieces.filter((held) => held.url !== patch.gone);
      const back = FIRST.find((held) => held.url === patch.back);
      if (back) one.pieces = [back, ...one.pieces];
    } else finish(one);
    return { status: 200, data: one };
  };
  return {
    handle,
    holds: (on: boolean) => {
      holds = on;
    },
    findsNothing: () => {
      nothing = true;
    },
  };
}
