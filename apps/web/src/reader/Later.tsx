import { Link } from 'react-router';
import { itemPlace } from './links';
import { Left, started } from './progress';
import { useMutationState } from '@tanstack/react-query';
import { useState } from 'react';
import { reason, sessionOver } from '../api/client';
import { ScreenHeader } from '../shell/ScreenHeader';
import { SourceTag } from '../ui/atoms';
import { Button } from '../ui/Button';
import { Chip } from '../ui/Chip';
import { Field } from '../ui/Field';
import { Input } from '../ui/Input';
import { Older, useOlder } from '../ui/Older';
import { ErrorState, LoadingRows } from '../ui/States';
import { Cell, Table, TableBody, TableHeader, TableRow, Th } from '../ui/Table';
import { EMPTY } from './copy';
import { age, PAGE, readingTotal, useItems, useSavePage, useTakeOff } from './queries';
import { useRowKeys } from './rowKeys';
import { onAir, takes, timeOf } from './sitting';
import { VerdictIcon } from './Worth';

const COLS = 'grid-cols-[24px_minmax(0,1fr)_160px_70px_90px_130px]';
const META = 'text-meta text-mute';

export function Later() {
  const older = useOlder(PAGE);
  const takeOff = useTakeOff('later');
  useRowKeys('l', takeOff);
  const items = useItems({ show: 'later', limit: older.ask });
  const [now] = useState(() => Date.now());
  // Only the unread, unless switched off (owner's request, 2026-12-26). Opening a piece marks
  // it read, so one begun and not finished is still listed: it is what waits to be gone on with.
  const [onlyUnread, setOnlyUnread] = useState(true);
  const rows = (items.data ?? []).filter((item) => !onlyUnread || item.unread || started(item));
  const save = useSavePage();
  const [url, setUrl] = useState('');
  const [missing, setMissing] = useState(false);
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
        {items.isSuccess && (
          <span className={META}>
            {items.data.length >= older.limit && 'Newest '}
            {readingTotal(rows.map((item) => (onAir(item) ? 0 : takes(item))))}
          </span>
        )}
        <Chip
          on={onlyUnread}
          onClick={() => {
            setOnlyUnread(!onlyUnread);
          }}
        >
          Unread
        </Chip>
      </ScreenHeader>
      <form
        className="flex flex-col gap-8 border-b border-rule px-16 py-dn-4"
        onSubmit={(e) => {
          e.preventDefault();
          setMissing(!url.trim());
          if (url.trim() && !fetching)
            save.mutate(url.trim(), {
              onSuccess: () => {
                setUrl('');
              },
            });
        }}
      >
        <div className="flex max-w-760 items-end gap-8">
          <Field
            label="Page address"
            className="flex-1"
            error={
              missing ? (
                'Type the address of the page to save'
              ) : refused ? (
                <>
                  {reason(sent.error)} <span className="text-mute">{String(sent.variables)}</span>
                </>
              ) : null
            }
          >
            <Input
              size="md"
              aria-label="Page address"
              value={url}
              onChange={(e) => {
                setUrl(e.target.value);
                setMissing(false);
                setDismissed(sent?.submittedAt ?? 0);
              }}
            />
          </Field>
          <Button type="submit" size="md" disabled={fetching}>
            {fetching ? 'Fetching' : 'Save page'}
          </Button>
        </div>
      </form>
      <Table label="Read later" className="flex min-h-0 flex-1 flex-col">
        <TableHeader className={COLS}>
          <Th>
            <span className="sr-only">Source</span>
          </Th>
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
              <Cell className={`${META} flex justify-end`}>
                {started(item) ? <Left item={item} /> : timeOf(item)}
              </Cell>
              <Cell className={META}>{item.later_at ? age(item.later_at, now) : ''}</Cell>
              <Cell className="justify-self-end">
                <Button
                  aria-label={`Remove from list: ${item.title}`}
                  onClick={() => {
                    takeOff(item.id);
                  }}
                >
                  Remove from list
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
              <Cell className="px-16 py-24 text-mute">
                {items.data.length > 0 ? EMPTY.filter : EMPTY.later}
              </Cell>
            </div>
          )}
          <Older older={older} held={items.data?.length} busy={items.isFetching} />
        </TableBody>
      </Table>
    </main>
  );
}
