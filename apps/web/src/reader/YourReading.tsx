import { useState, type KeyboardEvent } from 'react';
import type { Reading } from '../api/client';
import { Link } from 'react-router';
import { Card } from '../ui/Card';
import { Chip } from '../ui/Chip';
import { ErrorState } from '../ui/States';
import { covered, inPages, inTime, pageAt, paceOf, pagesIn, percent } from './book';
import { useReading } from './bookQueries';

const DAY = new Intl.DateTimeFormat('en-GB', { weekday: 'short', day: 'numeric', month: 'short' });
/** As many books are listed; the figures are of all of them. */
const LISTED = 6;

type Totals = Pick<
  Reading['books'][number],
  'seconds' | 'read' | 'sessions' | 'listened' | 'heard' | 'plain'
>;

/** The figures under the picture: what they are, and what they come to. */
function Figures({ all }: { all: [string, string | null][] }) {
  return (
    <dl className="grid grid-cols-[repeat(auto-fit,minmax(130px,1fr))] gap-x-24 gap-y-8">
      {all
        .filter(([, value]) => value !== null)
        .map(([name, value]) => (
          <div key={name}>
            <dt className="text-sm text-mute">{name}</dt>
            <dd className="font-semibold">{value}</dd>
          </div>
        ))}
    </dl>
  );
}

const figuresOf = ({ seconds, read, sessions, listened, plain }: Totals) => ({
  time: ['Time read', seconds ? inTime(seconds / 60) : 'None yet'] as [string, string],
  // Read aloud, on an iPhone or iPad.
  heard: [
    ['Time listened', listened ? inTime(listened / 60) : null],
    ['Usual speed', listened ? `${String(Math.round((plain / listened) * 20) / 20)}×` : null],
    ['Saved by speed', plain - listened >= 60 ? inTime((plain - listened) / 60) : null],
  ] as [string, string | null][],
  rest: [
    ['Pages a minute', paceOf(read, seconds)?.toFixed(1) ?? null],
    ['Sessions', String(sessions)],
    ['Average session', sessions ? inTime((seconds + listened) / 60 / sessions) : null],
  ] as [string, string | null][],
});

/** The book from its first page to its last, with a piece for what each session read of it. */
function Strip({
  letters,
  at,
  sessions,
}: Pick<Reading, 'sessions'> & { letters: number; at: number }) {
  const [told, setTold] = useState<string | null>(null);
  const pieces = sessions.flatMap((session) =>
    session.pieces.map(([from, to]) => ({
      from,
      to,
      aloud: session.aloud,
      says: `${DAY.format(Date.parse(session.began_at))}: ${session.aloud ? 'listened to ' : ''}${inPages(session.letters)} in ${inTime(session.seconds / 60)}, from page ${String(pageAt(from))}`,
    })),
  );
  // One of them is reached with Tab, and the others from it with the arrows.
  const [on, setOn] = useState<number | null>(null);
  const reached = Math.min(on ?? Infinity, pieces.length - 1);
  const onKeyDown = (e: KeyboardEvent<HTMLDivElement>) => {
    const by = { ArrowRight: 1, ArrowLeft: -1 }[e.key];
    if (!by) return;
    e.preventDefault();
    const next = Math.max(0, Math.min(pieces.length - 1, reached + by));
    setOn(next);
    e.currentTarget.querySelectorAll('button')[next]?.focus();
  };
  const share = (n: number) => `${String((n / Math.max(1, letters)) * 100)}%`;
  // Read before sessions were counted, or passed over.
  const untold = at - covered(pieces.map(({ from, to }) => [from, Math.min(to, at)])) > 1500;
  return (
    <div className="flex flex-col gap-4">
      <div
        role="toolbar"
        aria-label="Sessions, from the first page to the last"
        onKeyDown={onKeyDown}
        className="relative h-40 overflow-hidden rounded-8 bg-line"
      >
        <span
          aria-hidden="true"
          className="absolute inset-y-0 left-0 bg-accent/25"
          style={{ width: share(at) }}
        />
        {pieces.map(({ from, to, says, aloud }, n) => (
          <button
            key={n}
            type="button"
            aria-label={says}
            tabIndex={n === reached ? 0 : -1}
            onFocus={() => {
              setOn(n);
              setTold(says);
            }}
            onMouseEnter={() => {
              setTold(says);
            }}
            onClick={() => {
              setTold(says);
            }}
            // Where it is in the book is computed, so it is not a design value.
            style={{ left: share(from), width: `max(2px, calc(${share(to - from)} - 2px))` }}
            className={`absolute inset-y-0 hover:brightness-125 focus-visible:-outline-offset-4 focus-visible:outline-bg ${aloud ? 'bg-a2' : 'bg-accent'}`}
          />
        ))}
      </div>
      <p className="flex justify-between gap-16 text-meta text-mute">
        <span>Page 1</span>
        <span className="text-center text-ink">
          {told ??
            [
              pieces.length > 0 ? 'Each piece was read in one session.' : 'No session yet.',
              pieces.some(({ aloud }) => aloud) && 'What you listened to is blue.',
              untold && 'The paler part was not timed.',
            ]
              .filter(Boolean)
              .join(' ')}
        </span>
        <span>{pagesIn(letters)}</span>
      </p>
    </div>
  );
}

/** Each book read, how far, and how long it took. */
function Rows({ books }: { books: Reading['books'] }) {
  return (
    <>
      <ul className="flex flex-col gap-8">
        {books.slice(0, LISTED).map((book) => (
          <li
            key={book.id}
            className="grid min-h-24 grid-cols-[minmax(0,11fr)_minmax(0,14fr)_160px] items-center gap-16"
          >
            <Link to={`/books/${String(book.id)}`} className="truncate text-ink hover:underline">
              {book.title}
            </Link>
            <span className="h-8 overflow-hidden rounded-pill bg-line">
              <span
                role="img"
                aria-label={
                  book.shelf === 'done' ? 'Finished' : `${percent(book.at, book.letters)} read`
                }
                className="block h-full bg-accent"
                style={{ width: book.shelf === 'done' ? '100%' : percent(book.at, book.letters) }}
              />
            </span>
            <span className="text-right text-meta text-mute">
              {inTime((book.seconds + book.listened) / 60)}, {book.sessions}{' '}
              {book.sessions === 1 ? 'session' : 'sessions'}
            </span>
          </li>
        ))}
      </ul>
      {books.length > LISTED && (
        <p className="text-meta text-mute">
          The {LISTED} read last. The figures are of all {books.length}.
        </p>
      )}
    </>
  );
}

/**
 * How long the owner reads and how much: of the book being read, or of all of them (owner's
 * choice, 2026-12-27). It is not shown until there is something to tell, unless it is to say
 * that it will be (`invite`).
 */
export function YourReading({ invite = false }: { invite?: boolean }) {
  const reading = useReading();
  const [wide, setWide] = useState(false);
  if (reading.isError) {
    return <ErrorState what="your reading" onRetry={() => void reading.refetch()} />;
  }
  if (!reading.data) return null;
  const { current, sessions, books } = reading.data;
  const timed = books.filter((book) => book.sessions > 0);
  if (timed.length === 0 && !invite) return null;
  const now = books.find((book) => book.id === current);
  const book = wide ? undefined : now;
  const sum = (of: keyof Totals) => timed.reduce((total, one) => total + one[of], 0);
  const pace = book && paceOf(book.read, book.seconds);
  const { time, heard, rest } = figuresOf(
    book ?? {
      seconds: sum('seconds'),
      read: sum('read'),
      sessions: sum('sessions'),
      listened: sum('listened'),
      heard: sum('heard'),
      plain: sum('plain'),
    },
  );

  return (
    <Card aria-label="Your reading" className="flex flex-col gap-16 p-16">
      <div className="flex items-start justify-between gap-16">
        <div className="flex min-w-0 flex-col gap-4">
          <h2 className="text-read font-semibold">Your reading</h2>
          {/* To the book, where it was left (owner's request, 2026-12-29). */}
          {book && (
            <Link
              to={`/books/${String(book.id)}`}
              className="truncate text-mute hover:text-ink hover:underline"
            >
              {book.title}
            </Link>
          )}
        </div>
        {now && timed.length > 0 && (
          <div role="group" aria-label="Of what" className="flex flex-none gap-8">
            <Chip
              on={!wide}
              onClick={() => {
                setWide(false);
              }}
            >
              This book
            </Chip>
            <Chip
              on={wide}
              onClick={() => {
                setWide(true);
              }}
            >
              All books
            </Chip>
          </div>
        )}
      </div>
      {timed.length === 0 ? (
        <p className="text-mute">
          Read a few pages, and how long and how fast you read shows here. Only time with a page
          open in front of you counts.
        </p>
      ) : (
        <>
          {book ? (
            <Strip key={book.id} letters={book.letters} at={book.at} sessions={sessions} />
          ) : (
            <Rows books={timed} />
          )}
          <Figures
            all={[
              time,
              [
                'Length',
                book
                  ? `${String(Math.min(pageAt(book.at), pagesIn(book.letters)))} of ${inPages(book.letters)}`
                  : `${inPages(sum('read') + sum('heard'))} in ${String(timed.length)} ${timed.length === 1 ? 'book' : 'books'}`,
              ],
              ...heard,
              ...rest,
              [
                'Left at your pace',
                book && pace ? inTime((book.letters - book.at) / 1500 / pace) : null,
              ],
            ]}
          />
        </>
      )}
    </Card>
  );
}
