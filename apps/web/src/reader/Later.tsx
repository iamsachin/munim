import { Link } from 'react-router';
import { itemPlace } from './links';
import { Left, started } from './progress';
import { useMutationState } from '@tanstack/react-query';
import { useState } from 'react';
import { reason, sessionOver } from '../api/client';
import { ScreenHeader } from '../shell/ScreenHeader';
import { SourceTag } from '../ui/atoms';
import { Button } from '../ui/Button';
import { Input } from '../ui/Input';
import { ErrorState, LoadingRows } from '../ui/States';
import { Cell, Table, TableBody, TableHeader, TableRow, Th } from '../ui/Table';
import { EMPTY } from './copy';
import { age, readingTotal, useChangeItem, useItems, useSavePage } from './queries';

const COLS = 'grid-cols-[40px_minmax(0,1fr)_160px_70px_90px_70px]';
const META = 'font-mono text-meta text-mute';

export function Later() {
  const items = useItems({ show: 'later' });
  const change = useChangeItem();
  const [now] = useState(() => Date.now());
  const rows = items.data ?? [];
  const save = useSavePage();
  const [url, setUrl] = useState('');
  // The last page sent, from here or from the command palette.
  const sent = useMutationState({ filters: { mutationKey: ['page'] } }).at(-1);
  const fetching = sent?.status === 'pending';
  // A refusal is shown until the address is changed.
  const [dismissed, setDismissed] = useState(0);
  const refused =
    sent?.status === 'error' && sent.submittedAt !== dismissed && !sessionOver(sent.error);

  return (
    <main className="flex min-h-0 flex-1 flex-col">
      <ScreenHeader title="Read later">
        {items.isSuccess && <span className={META}>{readingTotal(rows)}</span>}
      </ScreenHeader>
      <form
        className="flex flex-col gap-6 border-b border-rule px-16 py-dn-4"
        onSubmit={(e) => {
          e.preventDefault();
          if (url.trim() && !fetching)
            save.mutate(url.trim(), {
              onSuccess: () => {
                setUrl('');
              },
            });
        }}
      >
        <div className="flex gap-6">
          <Input
            size="md"
            className="flex-1"
            aria-label="Page address"
            placeholder="Page address"
            value={url}
            onChange={(e) => {
              setUrl(e.target.value);
              setDismissed(sent?.submittedAt ?? 0);
            }}
          />
          <Button type="submit" size="stretch" disabled={fetching}>
            {fetching ? 'Fetching' : 'Save page'}
          </Button>
        </div>
        <div role="alert" className="flex gap-8 text-note text-a3 empty:hidden">
          {refused && (
            <>
              <span>{reason(sent.error)}</span>
              <span className="truncate font-mono text-meta text-mute">
                {String(sent.variables)}
              </span>
            </>
          )}
        </div>
      </form>
      <Table label="Read later" className="flex min-h-0 flex-1 flex-col">
        <TableHeader className={COLS}>
          <Th>Src</Th>
          <Th>Item</Th>
          <Th>From</Th>
          <Th className="text-right">Time</Th>
          <Th>Added</Th>
          <Th>
            <span className="sr-only">Actions</span>
          </Th>
        </TableHeader>
        <TableBody className="min-h-0 flex-1 overflow-y-auto">
          {rows.map((item) => (
            <TableRow key={item.id} className={`${COLS} items-center`}>
              <Cell>
                <SourceTag src={item.source} icon={item.icon} />
              </Cell>
              <Cell className="min-w-0 font-medium">
                {/* Read where everything is read: open in the Stream. */}
                <Link to={itemPlace(item.id)} className="block truncate text-ink hover:underline">
                  {item.title}
                </Link>
              </Cell>
              <Cell className={`${META} truncate`}>{item.origin}</Cell>
              <Cell className={`${META} flex justify-end`}>
                {started(item) ? <Left item={item} /> : `${String(item.minutes)} min`}
              </Cell>
              <Cell className={META}>{item.later_at ? age(item.later_at, now) : ''}</Cell>
              <Cell className="justify-self-end">
                <Button
                  aria-label={`Done: ${item.title}`}
                  onClick={() => {
                    change.mutate({ id: item.id, later: false });
                  }}
                >
                  Done
                </Button>
              </Cell>
            </TableRow>
          ))}
          {items.isPending && (
            <div role="row">
              <Cell>
                <LoadingRows what="the queue" />
              </Cell>
            </div>
          )}
          {items.isError && (
            <div role="row">
              <Cell>
                <ErrorState what="the queue" onRetry={() => void items.refetch()} />
              </Cell>
            </div>
          )}
          {items.isSuccess && rows.length === 0 && (
            <div role="row">
              <Cell className="px-16 py-24 text-mute">{EMPTY.later}</Cell>
            </div>
          )}
        </TableBody>
      </Table>
    </main>
  );
}
