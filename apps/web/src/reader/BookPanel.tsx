import { useQuery } from '@tanstack/react-query';
import { useDeferredValue, useEffect, useRef, useState } from 'react';
import { api, type BookDetail, type BookFound } from '../api/client';
import { FACES, SIZES, SPACINGS } from '../theme';
import { Found } from '../ui/atoms';
import { Button } from '../ui/Button';
import { Chip } from '../ui/Chip';
import { cx } from '../ui/cx';
import { Input } from '../ui/Input';
import { EmptyState, ErrorState, LoadingRows } from '../ui/States';
import { BOOK_WIDTHS, GROUNDS, LAYOUTS, pageAt, type BookText, type Spot } from './book';
import { EMPTY } from './copy';

export type PanelName = 'contents' | 'search' | 'text';
export const PANELS: { name: PanelName; key: string; says: string }[] = [
  { name: 'contents', key: 'c', says: 'Contents' },
  { name: 'search', key: 'f', says: 'Search' },
  { name: 'text', key: 't', says: 'Text' },
];

const keys = <T extends object>(table: T) => Object.keys(table) as (keyof T)[];
type Jump = (to: Spot) => void;

/** What stands beside the page: one thing at a time, so the page keeps its room. */
export function BookPanel({
  name,
  book,
  at,
  marks,
  text,
  onText,
  onJump,
  onFound,
  onUnmark,
  onClose,
}: {
  name: PanelName;
  book: BookDetail;
  /** The letters before the page on screen. */
  at: number;
  marks: BookDetail['bookmarks'];
  text: BookText;
  onText: (patch: Partial<BookText>) => void;
  onJump: Jump;
  onFound: (hit: BookFound) => void;
  onUnmark: (id: number) => void;
  onClose: () => void;
}) {
  const title = { contents: 'Contents', search: 'Search this book', text: 'Text' }[name];
  return (
    <aside
      aria-label={title}
      className="flex w-372 flex-none flex-col border-l border-line bg-panel"
    >
      <div className="flex min-h-46 items-center justify-between border-b border-line px-16">
        <h2 className="text-read font-semibold">{title}</h2>
        <Button onClick={onClose}>Close</Button>
      </div>
      <div className="flex min-h-0 flex-1 flex-col gap-16 overflow-y-auto p-16">
        {name === 'contents' && (
          <Contents book={book} at={at} marks={marks} onJump={onJump} onUnmark={onUnmark} />
        )}
        {name === 'search' && <Search book={book} onFound={onFound} />}
        {name === 'text' && <TextChoices text={text} onText={onText} />}
      </div>
    </aside>
  );
}

function Contents({
  book,
  at,
  marks,
  onJump,
  onUnmark,
}: {
  book: BookDetail;
  at: number;
  marks: BookDetail['bookmarks'];
  onJump: Jump;
  onUnmark: (id: number) => void;
}) {
  const [shown, setShown] = useState<'chapters' | 'bookmarks'>('chapters');
  const now = book.contents.findLastIndex((line) => line.at <= at);
  const current = useRef<HTMLButtonElement>(null);
  // Seen at once, in a book of hundreds of chapters too.
  useEffect(() => {
    current.current?.scrollIntoView({ block: 'center' });
  }, [shown]);
  return (
    <>
      <div role="group" aria-label="Show" className="flex gap-8">
        <Chip
          on={shown === 'chapters'}
          onClick={() => {
            setShown('chapters');
          }}
        >
          Chapters
        </Chip>
        <Chip
          on={shown === 'bookmarks'}
          onClick={() => {
            setShown('bookmarks');
          }}
        >
          Bookmarks <span className="font-normal text-mute">{marks.length}</span>
        </Chip>
      </div>
      {shown === 'chapters' ? (
        <nav aria-label="Chapters" className="flex flex-col">
          {book.contents.length === 0 && <EmptyState compact>{EMPTY.contents}</EmptyState>}
          {book.contents.map((line, n) => (
            <button
              key={n}
              ref={n === now ? current : undefined}
              type="button"
              aria-current={n === now ? 'location' : undefined}
              onClick={() => {
                onJump({ unit: line.unit, char: 0 });
              }}
              className={cx(
                'flex min-h-32 flex-none cursor-pointer items-center justify-between gap-16 rounded-5 px-8 text-left hover:bg-card hover:text-ink',
                line.depth > 0 && 'pl-24',
                n === now ? 'row-bar bg-card font-semibold text-ink' : 'text-mute',
              )}
            >
              <span className="truncate">{line.text}</span>
              <span className="text-meta font-normal text-mute">{pageAt(line.at)}</span>
            </button>
          ))}
        </nav>
      ) : marks.length === 0 ? (
        <EmptyState compact>{EMPTY.bookmarks}</EmptyState>
      ) : (
        <ul className="flex flex-col">
          {marks.map((mark) => (
            <li key={mark.id} className="flex items-center gap-8 border-b border-rule">
              <button
                type="button"
                onClick={() => {
                  onJump({ unit: mark.unit, char: mark.char });
                }}
                className="flex min-w-0 flex-1 cursor-pointer flex-col gap-4 rounded-5 px-8 py-8 text-left hover:bg-card"
              >
                <span className="line-clamp-2">{mark.words}</span>
                <span className="text-meta text-mute">Page {pageAt(mark.at)}</span>
              </button>
              <Button
                danger
                aria-label={`Remove the bookmark on page ${String(pageAt(mark.at))}`}
                onClick={() => {
                  onUnmark(mark.id);
                }}
              >
                Remove
              </Button>
            </li>
          ))}
        </ul>
      )}
    </>
  );
}

const FEWEST = 3;
const MOST = 200;

function Search({ book, onFound }: { book: BookDetail; onFound: (hit: BookFound) => void }) {
  const [words, setWords] = useState('');
  const q = useDeferredValue(words.trim());
  const search = useQuery({
    queryKey: ['book-search', book.id, q],
    queryFn: () => api.searchBook(book.id, q),
    enabled: q.length >= FEWEST,
    staleTime: Infinity,
  });
  const hits = search.data ?? [];
  return (
    <>
      <Input
        id="book-search"
        type="search"
        size="md"
        aria-label="Search this book"
        placeholder="Words in this book"
        value={words}
        onChange={(e) => {
          setWords(e.target.value);
        }}
      />
      <p role="status" className="text-meta text-mute">
        {q.length < FEWEST
          ? 'Type three letters or more.'
          : search.isSuccess &&
            (hits.length === MOST
              ? `The first ${String(MOST)} places`
              : `${String(hits.length)} ${hits.length === 1 ? 'place' : 'places'}`)}
      </p>
      {search.isLoading && <LoadingRows what="the search" rows={4} />}
      {search.isError && <ErrorState what="the search" onRetry={() => void search.refetch()} />}
      <div className="flex flex-col">
        {hits.map((hit) => (
          <button
            key={`${String(hit.unit)} ${String(hit.start)}`}
            type="button"
            onClick={() => {
              onFound(hit);
            }}
            className="flex cursor-pointer flex-col gap-4 border-b border-rule px-8 py-8 text-left hover:bg-card"
          >
            <span className="line-clamp-3">
              {hit.before}
              <Found>{hit.words}</Found>
              {hit.after}
            </span>
            <span className="truncate text-meta text-mute">
              Page {pageAt(hit.at)}
              {hit.chapter && ` · ${hit.chapter}`}
            </span>
          </button>
        ))}
      </div>
    </>
  );
}

function TextChoices({
  text,
  onText,
}: {
  text: BookText;
  onText: (patch: Partial<BookText>) => void;
}) {
  const row = <K extends keyof BookText>(
    name: string,
    key: K,
    choices: readonly BookText[K][],
    face?: (choice: BookText[K]) => string,
  ) => (
    <div className="flex flex-col gap-4">
      <span id={`book-${key}`} className="text-sm text-mute">
        {name}
      </span>
      <div role="group" aria-labelledby={`book-${key}`} className="flex flex-wrap gap-8">
        {choices.map((choice) => (
          <Chip
            key={choice}
            on={text[key] === choice}
            style={face && { fontFamily: face(choice) }}
            onClick={() => {
              onText({ [key]: choice });
            }}
          >
            {choice}
          </Chip>
        ))}
      </div>
    </div>
  );
  return (
    <>
      {row('Move by', 'layout', keys(LAYOUTS))}
      {row('Font', 'face', keys(FACES), (face) => FACES[face])}
      {row('Size', 'size', keys(SIZES))}
      {row('Spacing', 'spacing', keys(SPACINGS))}
      {row('Width', 'width', keys(BOOK_WIDTHS))}
      {row('Page', 'ground', keys(GROUNDS))}
      <p className="text-meta text-mute">
        For books only, and kept in this browser. Articles have their own settings.
      </p>
    </>
  );
}
