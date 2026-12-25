import { useQuery } from '@tanstack/react-query';
import { useState } from 'react';
import { api, type ActivityShow } from '../api/client';
import { EMPTY, outcomeOf } from '../reader/copy';
import { AiBadge, SourceTag, StatusDot } from '../ui/atoms';
import { Chip } from '../ui/Chip';
import { Older, useOlder } from '../ui/Older';
import { ErrorState, LoadingRows } from '../ui/States';
import { Cell, Table, TableHeader, TableRow, Th } from '../ui/Table';

const COLS = 'grid-cols-[34px_112px_minmax(0,1fr)_minmax(0,1.4fr)]';
const SHOWS: readonly [ActivityShow, string][] = [
  ['all', 'All'],
  ['problems', 'Problems'],
  ['x', 'X'],
  ['ai', 'AI'],
];
// A log is read for when a thing happened, so it says the time and not how long ago.
const WHEN = new Intl.DateTimeFormat('en-GB', {
  day: 'numeric',
  month: 'short',
  hour: '2-digit',
  minute: '2-digit',
});

/**
 * What Munim fetched in the last thirty days, newest first. Each run of a source is one line
 * however many feeds it checked; a search of X, a page saved and a call to a model are lines
 * of their own. Nothing here can be changed: it is a record.
 */
export function Activity() {
  const [show, setShow] = useState<ActivityShow>('all');
  const older = useOlder(300, show);
  const log = useQuery({
    queryKey: ['activity', show, older.ask],
    queryFn: () => api.activity(show, older.ask),
    // The lines stay while older ones are fetched, but not under another filter's name.
    placeholderData: (previous, was) => (was?.queryKey[1] === show ? previous : undefined),
    refetchInterval: 60_000,
  });

  return (
    <main className="flex min-h-0 flex-1 flex-col overflow-y-auto">
      <div className="flex flex-wrap items-center gap-x-16 gap-y-8 border-b border-line px-16 py-16">
        <title>Activity · Munim</title>
        <h1 className="text-title font-semibold">Activity</h1>
        <div role="group" aria-label="Show" className="flex gap-8">
          {SHOWS.map(([code, name]) => (
            <Chip
              key={code}
              on={show === code}
              onClick={() => {
                setShow(code);
              }}
            >
              {name}
            </Chip>
          ))}
        </div>
        <span className="text-note text-mute">
          What Munim fetched in the last 30 days: one line for each run.
        </span>
      </div>
      <Table label="Activity" className="max-w-1200">
        <TableHeader className={COLS}>
          <Th>
            <span className="sr-only">Source</span>
          </Th>
          <Th>When</Th>
          <Th>What</Th>
          <Th>Result</Th>
        </TableHeader>
        {log.isPending && <LoadingRows what="the activity log" />}
        {log.isError && <ErrorState what="the activity log" onRetry={() => void log.refetch()} />}
        {log.data?.length === 0 && (
          <div role="row">
            <Cell className="px-16 py-dn-6 text-mute">
              {show === 'all' ? EMPTY.activity : EMPTY.filter}
            </Cell>
          </div>
        )}
        {log.data?.map((line, n) => (
          <TableRow
            key={`${line.at} ${String(n)}`}
            hover={false}
            className={`${COLS} items-baseline`}
          >
            <Cell>{line.source === 'AI' ? <AiBadge /> : <SourceTag src={line.source} />}</Cell>
            <Cell className="text-meta whitespace-nowrap text-mute">
              <time dateTime={line.at}>{WHEN.format(new Date(line.at))}</time>
            </Cell>
            <Cell className="min-w-0 truncate" title={line.what}>
              {line.what}
            </Cell>
            <Cell className="flex min-w-0 flex-col gap-2">
              <span className="flex items-center gap-8 text-note">
                <StatusDot tone={line.problem ? 'a3' : 'ok'} />
                {outcomeOf(line)}
              </span>
              {/* Why it gave nothing, or what went wrong on the way: each failing feed by name. */}
              {line.problem && (
                <span className="text-note text-pretty text-a3">{line.problem}</span>
              )}
            </Cell>
          </TableRow>
        ))}
      </Table>
      <div className="max-w-1200">
        <Older older={older} held={log.data?.length} noun="lines" busy={log.isFetching} />
      </div>
      <p className="px-16 py-8 text-note text-mute">
        A search of X says how many posts X returned, which is what it charges for. Pictures and
        link titles are not listed.
      </p>
    </main>
  );
}
