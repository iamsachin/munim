import { useState } from 'react';
import { Link, useParams } from 'react-router';
import { ScreenHeader } from '../shell/ScreenHeader';
import { SectionLabel, SourceTag } from '../ui/atoms';
import { Older, useOlder } from '../ui/Older';
import { ErrorState, LoadingRows } from '../ui/States';
import { Cell, Table, TableBody, TableHeader, TableRow, Th } from '../ui/Table';
import { HighlightList } from './Highlights';
import { itemPlace } from './links';
import { age, PAGE, useHighlights, useItems } from './queries';
import { VerdictIcon } from './Worth';

const COLS = 'grid-cols-[24px_minmax(0,1fr)_200px_64px]';
const META = 'text-meta text-mute';

/**
 * Everything under one tag: the items that have it, then the highlights that do (owner's
 * request, 2026-12-07; not in the handoff). Each tag is a view of its own, reached from the
 * sidebar and from the tag wherever it is shown.
 */
export function TagScreen() {
  const { name = '' } = useParams();
  const older = useOlder(PAGE, name);
  const items = useItems({ tag: name, limit: older.ask });
  const highlights = useHighlights();
  const [now] = useState(() => Date.now());
  const marked = highlights.data?.filter((h) => h.tags.includes(name)).length ?? 0;

  return (
    <main className="flex min-h-0 flex-1 flex-col overflow-y-auto">
      <ScreenHeader title={name}>
        <span className="text-note text-mute">Everything you tagged with it.</span>
      </ScreenHeader>
      <Table label={`Items tagged ${name}`}>
        <TableHeader className={COLS}>
          <Th>
            <span className="sr-only">Source</span>
          </Th>
          <Th>Item</Th>
          <Th>From</Th>
          <Th className="text-right">Age</Th>
        </TableHeader>
        <TableBody>
          {items.data?.map((item) => (
            <TableRow key={item.id} className={`${COLS} items-center`}>
              <Cell>
                <SourceTag src={item.source} icon={item.icon} />
              </Cell>
              <Cell className="flex min-w-0 items-center gap-8 font-semibold">
                {/* Read where everything is read: open in the Stream. */}
                <Link to={itemPlace(item.id)} className="block truncate text-ink hover:underline">
                  {item.title}
                </Link>
                <VerdictIcon verdict={item.verdict} />
              </Cell>
              <Cell className={`${META} truncate`}>{item.origin}</Cell>
              <Cell className={`${META} text-right`}>{age(item.published_at, now)}</Cell>
            </TableRow>
          ))}
          {items.isPending && (
            <div role="row">
              <Cell>
                <LoadingRows what="tagged items" />
              </Cell>
            </div>
          )}
          {items.isError && (
            <div role="row">
              <Cell>
                <ErrorState what="the tagged items" onRetry={() => void items.refetch()} />
              </Cell>
            </div>
          )}
          {items.data?.length === 0 && (
            <div role="row">
              <Cell className="px-16 py-24 text-mute">
                {marked ? 'No item has this tag.' : 'Nothing has this tag.'}
              </Cell>
            </div>
          )}
          <Older older={older} held={items.data?.length} busy={items.isFetching} />
        </TableBody>
      </Table>
      {marked > 0 && (
        <div className="flex flex-col gap-8 p-16">
          <SectionLabel as="h2">Highlights</SectionLabel>
          <HighlightList shown={highlights.data?.filter((h) => h.tags.includes(name))} />
        </div>
      )}
    </main>
  );
}
