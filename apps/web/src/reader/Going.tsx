import { useQueryClient } from '@tanstack/react-query';
import { useState } from 'react';
import { Link } from 'react-router';
import { api, type Book, type Item } from '../api/client';
import { ScreenHeader } from '../shell/ScreenHeader';
import { removeLater, useHidden } from '../shell/Undo';
import { SourceTag } from '../ui/atoms';
import { Button } from '../ui/Button';
import { ErrorState, LoadingRows } from '../ui/States';
import { Cell, Table, TableBody, TableHeader, TableRow, Th } from '../ui/Table';
import { readingTime } from './book';
import { useBooks } from './bookQueries';
import { EMPTY } from './copy';
import { Cover } from './Cover';
import { itemPlace } from './links';
import { Bar, minutesLeft, started } from './progress';
import { age, useItems } from './queries';

const COLS = 'grid-cols-[36px_minmax(0,1fr)_200px_180px_90px_110px]';
const META = 'text-meta text-mute';

/** Something begun and not finished: an item, or a book from the Reading shelf. */
export type Begun = {
  key: string;
  title: string;
  from: string;
  to: string;
  /** When it was last read. */
  at: string;
  progress: number;
  left: string;
} & ({ item: Item; book?: undefined } | { book: Book; item?: undefined });

/** What is begun, the last read first (owner's request, mocked and approved 2026-12-28). */
export function useBegun(limit?: number) {
  const items = useItems({ show: 'begun', limit });
  const books = useBooks();
  const hidden = useHidden();
  const all: Begun[] = [
    ...(items.data ?? []).filter(started).map((item) => ({
      key: `begun:item:${String(item.id)}`,
      title: item.title,
      from: item.origin,
      to: itemPlace(item.id),
      at: item.reached_at ?? item.published_at,
      progress: item.progress,
      left: `${String(minutesLeft(item))} min left`,
      item,
    })),
    ...(books.data ?? [])
      .filter((book) => book.shelf === 'reading')
      .map((book) => ({
        key: `begun:book:${String(book.id)}`,
        title: book.title,
        from: book.author,
        to: `/books/${String(book.id)}`,
        at: book.read_at ?? book.added_at,
        progress: book.at / book.letters,
        left: `${readingTime(book.letters - book.at)} left`,
        book,
      })),
  ];
  return {
    list: all
      .filter(({ key }) => !hidden.has(key))
      .sort((a, b) => Date.parse(b.at) - Date.parse(a.at))
      .slice(0, limit),
    isPending: items.isPending || books.isPending,
    isError: items.isError || books.isError,
    refetch: () => {
      if (items.isError) void items.refetch();
      if (books.isError) void books.refetch();
    },
  };
}

export const Left = ({ of }: { of: Begun }) => (
  <span className={`${META} inline-flex items-center gap-8 whitespace-nowrap`}>
    <Bar progress={of.progress} />
    {of.left}
  </span>
);

/** Everything begun and not finished, to go on with or to be done with. */
export function Going() {
  const begun = useBegun();
  const queries = useQueryClient();
  const [now] = useState(() => Date.now());
  const finish = ({ key, title, item, book }: Begun) => {
    removeLater(`${title} finished`, [key], async () => {
      if (item) await api.changeItem(item.id, { progress: 1, read: true });
      else await api.changeBook(book.id, { shelf: 'done' });
      await Promise.all(
        ['items', 'books', 'reading', 'counts'].map((name) =>
          queries.invalidateQueries({ queryKey: [name] }),
        ),
      );
    });
  };
  return (
    <main className="flex min-h-0 flex-1 flex-col">
      <ScreenHeader title="Continue reading">
        {!begun.isPending && !begun.isError && (
          <span className={META}>{begun.list.length} unfinished</span>
        )}
      </ScreenHeader>
      <Table label="Continue reading" className="flex min-h-0 flex-1 flex-col">
        <TableHeader className={COLS}>
          <Th>
            <span className="sr-only">Source</span>
          </Th>
          <Th>Item</Th>
          <Th>From</Th>
          <Th>Left</Th>
          <Th>Last read</Th>
          <Th>
            <span className="sr-only">Actions</span>
          </Th>
        </TableHeader>
        <TableBody className="min-h-0 flex-1 overflow-y-auto">
          {begun.list.map((one) => (
            <TableRow key={one.key} className={`${COLS} items-center`}>
              <Cell>
                {one.item ? (
                  <SourceTag src={one.item.source} icon={one.item.icon} />
                ) : (
                  // Too small for the words of a drawn one, which are beside it.
                  <Cover
                    book={{ ...one.book, title: '', author: '' }}
                    className="h-40 shadow-none!"
                  />
                )}
              </Cell>
              <Cell className="min-w-0 font-semibold">
                <Link to={one.to} className="block truncate text-ink hover:underline">
                  {one.title}
                </Link>
              </Cell>
              <Cell className={`${META} truncate`}>{one.from}</Cell>
              <Cell>
                <Left of={one} />
              </Cell>
              <Cell className={META}>{age(one.at, now)}</Cell>
              <Cell className="justify-self-end">
                <Button
                  aria-label={`Finished: ${one.title}`}
                  onClick={() => {
                    finish(one);
                  }}
                >
                  Finished
                </Button>
              </Cell>
            </TableRow>
          ))}
          {begun.isPending && (
            <div role="row">
              <Cell>
                <LoadingRows what="what you have begun" />
              </Cell>
            </div>
          )}
          {begun.isError && (
            <div role="row">
              <Cell>
                <ErrorState what="what you have begun" onRetry={begun.refetch} />
              </Cell>
            </div>
          )}
          {!begun.isPending && !begun.isError && begun.list.length === 0 && (
            <div role="row">
              <Cell className="px-16 py-24 text-mute">{EMPTY.begun}</Cell>
            </div>
          )}
        </TableBody>
      </Table>
    </main>
  );
}
