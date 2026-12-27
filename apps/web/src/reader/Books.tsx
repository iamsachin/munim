import { useState } from 'react';
import { Link } from 'react-router';
import type { Book } from '../api/client';
import { ScreenHeader } from '../shell/ScreenHeader';
import { Button, buttonClass } from '../ui/Button';
import { Chip } from '../ui/Chip';
import { Input } from '../ui/Input';
import { EmptyState, ErrorState, LoadingRows } from '../ui/States';
import { percent, readingTime, seriesOf } from './book';
import { AddBook, BookDetails, bookPlace, MailHere, Progress, SHELVES } from './BookForms';
import { useBooks } from './bookQueries';
import { EMPTY } from './copy';
import { Cover } from './Cover';
import { YourReading } from './YourReading';

/** What a book's tile says under its title. */
function stands(book: Book) {
  if (book.shelf === 'reading') {
    return `${percent(book.at, book.letters)} · ${readingTime(book.letters - book.at)} left`;
  }
  if (book.shelf === 'done') {
    return book.rating ? (
      <span role="img" aria-label={`${String(book.rating)} of 5 stars`}>
        {'★'.repeat(book.rating)}
      </span>
    ) : (
      'Finished'
    );
  }
  const time = readingTime(book.letters);
  return book.mailed ? `Came by mail · ${time}` : time;
}

function Tile({ book, onDetails }: { book: Book; onDetails: () => void }) {
  return (
    <li className="flex flex-col gap-8">
      <Link
        to={bookPlace(book.id)}
        className="rounded-4 motion-safe:transition-transform hover:-translate-y-4"
      >
        <span className="sr-only">Open {book.title}</span>
        <Cover book={book} />
      </Link>
      {book.shelf === 'reading' && <Progress book={book} bare />}
      <button
        type="button"
        title="Details of this book"
        onClick={onDetails}
        className="group flex cursor-pointer flex-col text-left text-meta text-mute"
      >
        <span className="line-clamp-2 text-base leading-title font-semibold text-ink group-hover:underline">
          {book.title}
        </span>
        <span className="truncate">{book.author}</span>
        {book.series && <span className="truncate">{seriesOf(book)}</span>}
        <span className="truncate">{stands(book)}</span>
      </button>
    </li>
  );
}

const GRID = 'grid grid-cols-[repeat(auto-fill,minmax(132px,1fr))] gap-24';

/** The owner's books, by their covers (owner's choice, 2026-12-27): the one being read on top. */
export function Books() {
  const query = useBooks();
  const [shelf, setShelf] = useState<Book['shelf'] | null>(null);
  const [words, setWords] = useState('');
  const [adding, setAdding] = useState<{ dropped?: File } | null>(null);
  const [shown, setShown] = useState<Book | null>(null);
  const [over, setOver] = useState(false);

  const all = query.data ?? [];
  const q = words.trim().toLowerCase();
  const rows = all.filter(
    (book) =>
      (!shelf || book.shelf === shelf) &&
      `${book.title} ${book.author} ${book.series}`.toLowerCase().includes(q),
  );
  const whole = !shelf && !q;
  // The list has what was read last first.
  const now = whole ? all.find((book) => book.shelf === 'reading') : undefined;
  const tiles = (books: Book[], className = GRID) => (
    <ul className={className}>
      {books.map((book) => (
        <Tile
          key={book.id}
          book={book}
          onDetails={() => {
            setShown(book);
          }}
        />
      ))}
    </ul>
  );
  const group = (name: string, books: Book[], className?: string) =>
    books.length > 0 && (
      <section aria-label={name} className="flex flex-col gap-16">
        <h2 className="text-read font-semibold">{name}</h2>
        {tiles(books, className)}
      </section>
    );
  const on = (one: Book['shelf']) => all.filter((book) => book.shelf === one && book !== now);

  return (
    <main
      className="relative flex min-h-0 flex-1 flex-col"
      onDragOver={(e) => {
        // Only a file from outside, not a cover or some words dragged about.
        if (!e.dataTransfer.types.includes('Files')) return;
        e.preventDefault();
        setOver(true);
      }}
      onDragLeave={(e) => {
        if (!e.currentTarget.contains(e.relatedTarget as Node | null)) setOver(false);
      }}
      onDrop={(e) => {
        const dropped = e.dataTransfer.files[0];
        if (!dropped) return;
        e.preventDefault();
        setOver(false);
        setAdding({ dropped });
      }}
    >
      <ScreenHeader title="Books">
        <div className="ml-auto flex gap-8">
          {all.length > 0 && (
            <Input
              type="search"
              aria-label="Find a book"
              placeholder="Title, author or series"
              className="w-200"
              value={words}
              onChange={(e) => {
                setWords(e.target.value);
              }}
            />
          )}
          <Button
            variant="primary"
            compact
            onClick={() => {
              setAdding({});
            }}
          >
            Add a book
          </Button>
        </div>
      </ScreenHeader>
      <div className="flex min-h-0 flex-1 flex-col gap-24 overflow-y-auto p-16">
        {query.isPending && <LoadingRows what="your books" />}
        {query.isError && <ErrorState what="your books" onRetry={() => void query.refetch()} />}
        {query.isSuccess && all.length === 0 && (
          <div className="flex max-w-[60ch] flex-col items-start gap-16 py-24">
            <h2 className="text-headline leading-headline font-semibold">No books yet</h2>
            <p className="text-mute">
              Add an EPUB, MOBI or AZW3 file and read it here. Your place and bookmarks are kept on
              your server. You can also drop a file anywhere on this page.
            </p>
            <MailHere />
          </div>
        )}
        {all.length > 0 && (
          <div role="group" aria-label="Shelf" className="flex gap-8">
            <Chip
              on={!shelf}
              onClick={() => {
                setShelf(null);
              }}
            >
              All <span className="font-normal text-mute">{all.length}</span>
            </Chip>
            {Object.entries(SHELVES).map(([key, name]) => (
              <Chip
                key={key}
                on={shelf === key}
                onClick={() => {
                  setShelf(key as Book['shelf']);
                }}
              >
                {name}{' '}
                <span className="font-normal text-mute">
                  {all.filter((book) => book.shelf === key).length}
                </span>
              </Chip>
            ))}
          </div>
        )}
        {whole ? (
          <div className="flex flex-col gap-40">
            {now && (
              <div className="flex flex-wrap items-start gap-40">
                <section
                  aria-label="Being read"
                  className="grid max-w-620 flex-1 basis-420 grid-cols-[172px_minmax(0,1fr)] items-center gap-24"
                >
                  <Link to={bookPlace(now.id)}>
                    <span className="sr-only">Open {now.title}</span>
                    <Cover book={now} />
                  </Link>
                  <div className="flex flex-col gap-8">
                    <h2 className="text-headline leading-headline font-semibold">{now.title}</h2>
                    <p className="text-mute">{now.author}</p>
                    {now.series && <p className="text-mute">{seriesOf(now)}</p>}
                    {now.chapter && <p>{now.chapter}</p>}
                    <Progress book={now} />
                    <div className="flex gap-8 pt-8">
                      <Link to={bookPlace(now.id)} className={buttonClass({ variant: 'primary' })}>
                        Continue reading
                      </Link>
                      <Button
                        size="mdw"
                        onClick={() => {
                          setShown(now);
                        }}
                      >
                        Details
                      </Button>
                    </div>
                  </div>
                </section>
                {/* The next ones beside it. More than that would make it one of many. */}
                {group(
                  'Reading',
                  on('reading').slice(0, 3),
                  'grid auto-cols-[132px] grid-flow-col gap-24',
                )}
              </div>
            )}
            <YourReading invite={now !== undefined} />
            {group('Also reading', on('reading').slice(3))}
            {group(SHELVES.want, on('want'))}
            {group(SHELVES.done, on('done'))}
          </div>
        ) : rows.length > 0 ? (
          tiles(rows)
        ) : (
          <EmptyState compact>{q ? EMPTY.shelf : EMPTY.onShelf}</EmptyState>
        )}
      </div>
      {over && (
        <div className="pointer-events-none absolute inset-8 z-10 grid place-items-center rounded-8 border-2 border-dashed border-accent bg-scrim text-title font-semibold">
          Drop to add to Books
        </div>
      )}
      {adding && (
        <AddBook
          dropped={adding.dropped}
          onClose={() => {
            setAdding(null);
          }}
        />
      )}
      {shown && (
        <BookDetails
          id={shown.id}
          title={shown.title}
          onClose={() => {
            setShown(null);
          }}
        />
      )}
    </main>
  );
}
