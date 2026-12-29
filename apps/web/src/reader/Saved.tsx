import { Link } from 'react-router';
import { itemPlace } from './links';
import { useState } from 'react';
import { ScreenHeader } from '../shell/ScreenHeader';
import { SourceTag } from '../ui/atoms';
import { Chip } from '../ui/Chip';
import { Older, useOlder } from '../ui/Older';
import { ErrorState, LoadingRows } from '../ui/States';
import { Cell, Table, TableBody, TableHeader, TableRow, Th } from '../ui/Table';
import { EMPTY } from './copy';
import { age, heldOf, kindOf, KINDS, PAGE, useItems, useTakeOff, type Kind } from './queries';
import { useRowKeys } from './rowKeys';
import { VerdictIcon } from './Worth';

const COLS = 'grid-cols-[56px_24px_minmax(0,1fr)_120px_160px_64px]';
const META = 'text-meta text-mute';

export function Saved() {
  const older = useOlder(PAGE);
  useRowKeys('s', useTakeOff('saved'));
  const items = useItems({ show: 'saved', limit: older.ask });
  const [kind, setKind] = useState<Kind | 'All'>('All');
  const [now] = useState(() => Date.now());
  const rows = (items.data ?? []).filter((item) => kind === 'All' || kindOf(item) === kind);

  return (
    <main className="flex min-h-0 flex-1 flex-col">
      <ScreenHeader title="Saved">
        <Chip
          on={kind === 'All'}
          onClick={() => {
            setKind('All');
          }}
        >
          All
        </Chip>
        {KINDS.map((k) => (
          <Chip
            key={k}
            on={kind === k}
            onClick={() => {
              setKind(k);
            }}
          >
            {k}s
          </Chip>
        ))}
      </ScreenHeader>
      <Table label="Saved" className="flex min-h-0 flex-1 flex-col">
        <TableHeader className={COLS}>
          <Th>Kind</Th>
          <Th>
            <span className="sr-only">Source</span>
          </Th>
          <Th>Item</Th>
          <Th>From</Th>
          <Th>Parsed</Th>
          <Th className="text-right">Saved</Th>
        </TableHeader>
        <TableBody className="min-h-0 flex-1 overflow-y-auto">
          {rows.map((item) => (
            <TableRow key={item.id} className={`${COLS} items-baseline`}>
              <Cell className="text-sm text-mute">{kindOf(item)}</Cell>
              <Cell>
                <SourceTag src={item.source} icon={item.icon} />
              </Cell>
              <Cell className="flex min-w-0 items-center gap-8 font-semibold">
                {/* Read where everything is read: open in the Stream. */}
                <Link
                  to={itemPlace(item.id)}
                  data-row={item.id}
                  className="block truncate text-ink hover:underline"
                >
                  {item.title}
                </Link>
                <VerdictIcon verdict={item.verdict} />
              </Cell>
              <Cell className={`${META} truncate`}>{item.origin}</Cell>
              <Cell className="text-sm text-mute">{heldOf(item)}</Cell>
              <Cell className={`${META} text-right`}>
                {item.saved_at ? age(item.saved_at, now) : ''}
              </Cell>
            </TableRow>
          ))}
          {items.isPending && (
            <div role="row">
              <Cell>
                <LoadingRows what="saved items" />
              </Cell>
            </div>
          )}
          {items.isError && (
            <div role="row">
              <Cell>
                <ErrorState what="your saved items" onRetry={() => void items.refetch()} />
              </Cell>
            </div>
          )}
          {items.isSuccess && rows.length === 0 && (
            <div role="row">
              <Cell className="px-16 py-24 text-mute">
                {kind === 'All' ? EMPTY.saved : EMPTY.filter}
              </Cell>
            </div>
          )}
          <Older older={older} held={items.data?.length} busy={items.isFetching} />
        </TableBody>
      </Table>
    </main>
  );
}
