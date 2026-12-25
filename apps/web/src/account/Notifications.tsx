import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { useState, type ReactNode } from 'react';
import { api, reason, type Notifications as Told, type NotifyRule } from '../api/client';
import { SectionLabel, SourceTag, SOURCES, type Source } from '../ui/atoms';
import { Button } from '../ui/Button';
import { Card } from '../ui/Card';
import { Chip } from '../ui/Chip';
import { cx } from '../ui/cx';
import { Wrong } from '../ui/Field';
import { ErrorState, LoadingRows } from '../ui/States';
import { Cell, Table, TableHeader, TableRow, Th } from '../ui/Table';
import { Toggle } from '../ui/Toggle';

type How = NonNullable<NotifyRule['how']>;

const HOWS: Record<How, string> = { off: 'Off', summary: 'Summary', now: 'At once' };
const KEY = ['notifications'];
const COLUMNS = 'grid-cols-[minmax(0,1fr)_72px_216px] items-center';

const plural = (n: number, one: string) =>
  `${n.toLocaleString('en-US')} ${n === 1 ? one : `${one}s`}`;

/** The marks of what is not a source: an eye, a page, a warning. */
const MARKS: Record<string, string> = {
  W: 'M2 12s4-7 10-7 10 7 10 7-4 7-10 7S2 12 2 12zM12 9a3 3 0 1 0 0 6 3 3 0 0 0 0-6z',
  D: 'M6 3h12v18H6zM9 8h6M9 12h6M9 16h3',
  P: 'M12 4 2.5 20h19zM12 10v5M12 17.5v.5',
};

function Mark({ group }: { group: string }) {
  if (group in SOURCES) return <SourceTag src={group as Source} />;
  return (
    <svg
      viewBox="0 0 24 24"
      aria-hidden="true"
      className="size-24 fill-none stroke-mute stroke-2 p-2"
      strokeLinecap="round"
      strokeLinejoin="round"
    >
      <path d={MARKS[group]} />
    </svg>
  );
}

/** One of a few, as chips. */
function Choice<T extends string | number>({
  label,
  value,
  options,
  onChange,
}: {
  label: string;
  value: T;
  options: readonly (readonly [T, string])[];
  onChange: (value: T) => void;
}) {
  return (
    <div role="group" aria-label={label} className="flex flex-wrap gap-4">
      {options.map(([one, words]) => (
        <Chip
          key={words}
          on={one === value}
          onClick={() => {
            onChange(one);
          }}
        >
          {words}
        </Chip>
      ))}
    </div>
  );
}

const hows = (summary: boolean) =>
  (Object.keys(HOWS) as How[])
    .filter((how) => summary || how !== 'summary')
    .map((how) => [how, HOWS[how]] as const);

/** What the past week would have sent with the settings as they are now. */
function LastWeek({ told }: { told: Told }) {
  const { now, by, summary, quiet } = told.week;
  return (
    <Card className="gap-4" aria-live="polite" aria-label="Last week, with these settings">
      <SectionLabel as="h2">Last week, with these settings</SectionLabel>
      {told.configured && told.phones > 0 && !told.on ? (
        <p>
          <span className="text-title font-semibold">None</span>{' '}
          <span className="text-mute">Notifications are off.</span>
        </p>
      ) : (
        <>
          <p>
            <span className="text-title font-semibold">
              {now ? `Up to ${plural(now, 'notification')}` : 'Nothing at once'}
            </span>{' '}
            <span className="text-mute">
              {summary ? 'and one summary a day' : 'and no summary'}
            </span>
          </p>
          <p className="text-note text-mute">
            {[
              ...by,
              summary && `${plural(summary, 'item')} in the summaries`,
              `${plural(quiet, 'item')} kept quiet`,
            ]
              .filter(Boolean)
              .join(' · ')}
          </p>
        </>
      )}
    </Card>
  );
}

/** Whether anything can be sent at all, and the switch once it can. */
function Sending({ told, onChange }: { told: Told; onChange: (on: boolean) => void }) {
  const says: ReactNode = !told.configured
    ? 'Nothing is sent yet: this Munim has no Apple key. README.md says how to set one.'
    : told.phones === 0 &&
      'Nothing is sent yet: open Settings, Notifications in the iPhone app and switch it on.';
  if (says) return <span className="text-note text-mute">{says}</span>;
  return (
    <span className="flex items-center gap-8">
      <Toggle on={told.on} label="Send to my iPhone" onChange={onChange} />
      <span className="font-semibold">Send to my iPhone</span>
    </span>
  );
}

/**
 * What the owner is told of on their iPhone (owner's request, mocked and approved 2026-12-25).
 * Everything is off until they say otherwise; each group is off, in a daily summary or told at
 * once, and any one of its own can be set apart from it.
 */
export function Notifications() {
  const queries = useQueryClient();
  const found = useQuery({ queryKey: KEY, queryFn: api.notifications, refetchInterval: 60_000 });
  const [open, setOpen] = useState<readonly string[]>([]);
  const kept = {
    // What was asked for before a change must not undo it.
    onMutate: () => queries.cancelQueries({ queryKey: KEY }),
    onSuccess: (told: Told) => {
      queries.setQueryData(KEY, told);
    },
  };
  const change = useMutation({ mutationFn: api.changeNotifications, ...kept });
  const rule = useMutation({ mutationFn: api.setNotifyRule, ...kept });
  const test = useMutation({ mutationFn: api.testNotification });
  const told = found.data;
  const wrong = change.error ?? rule.error ?? test.error;
  return (
    <main className="flex min-h-0 flex-1 flex-col overflow-y-auto">
      <title>Notifications · Munim</title>
      <div className="flex flex-wrap items-center gap-x-16 gap-y-8 border-b border-line px-16 py-16">
        <h1 className="text-title font-semibold">Notifications</h1>
        {told && (
          <Sending
            told={told}
            onChange={(on) => {
              change.mutate({ on });
            }}
          />
        )}
        {told?.configured && told.on && (
          <Button
            className="ml-auto"
            onClick={() => {
              test.mutate();
            }}
          >
            Send a test
          </Button>
        )}
        <div role="status" className="w-full empty:hidden">
          {wrong ? (
            <Wrong>{reason(wrong)}</Wrong>
          ) : (
            test.isSuccess && 'Sent. It is on its way to your iPhone.'
          )}
        </div>
      </div>
      {found.isPending && <LoadingRows what="your notifications" />}
      {found.isError && (
        <ErrorState what="your notifications" onRetry={() => void found.refetch()} />
      )}
      {told && (
        <div className="grid grid-cols-[minmax(0,1fr)_300px] items-start gap-16 p-16 max-[1100px]:grid-cols-1">
          <section className="min-w-0 rounded-6 border border-line bg-panel">
            <Table label="What you are told of">
              <TableHeader className={COLUMNS}>
                <Th>Tell me about</Th>
                <Th>Last week</Th>
                <Th>How</Th>
              </TableHeader>
              {told.groups.map((group) => {
                const apart = group.children.filter((child) => child.apart).length;
                const shown = open.includes(group.id);
                const name = (
                  <>
                    <Mark group={group.id} />
                    <span className="font-semibold">{group.name}</span>
                    {apart > 0 && <span className="text-meta text-mute">{apart} set apart</span>}
                  </>
                );
                return [
                  <TableRow key={group.id} hover={false} className={COLUMNS}>
                    <Cell className="min-w-0">
                      {group.children.length ? (
                        <button
                          type="button"
                          aria-expanded={shown}
                          className="flex min-h-28 w-full cursor-pointer items-center gap-8 text-left"
                          onClick={() => {
                            setOpen(
                              shown ? open.filter((id) => id !== group.id) : [...open, group.id],
                            );
                          }}
                        >
                          {name}
                          <span
                            aria-hidden="true"
                            className={cx('text-code text-mute', shown && 'rotate-90')}
                          >
                            ›
                          </span>
                        </button>
                      ) : (
                        <span className="flex min-h-28 items-center gap-8">{name}</span>
                      )}
                    </Cell>
                    <Cell className="text-mute">{group.week.toLocaleString('en-US')}</Cell>
                    <Cell>
                      <Choice
                        label={group.name}
                        value={group.how}
                        options={hows(group.summary)}
                        onChange={(how) => {
                          rule.mutate({ group: group.id, which: '', how });
                        }}
                      />
                    </Cell>
                  </TableRow>,
                  ...(shown
                    ? group.children.map((child) => (
                        <TableRow
                          key={`${group.id} ${child.which}`}
                          hover={false}
                          className={COLUMNS}
                        >
                          <Cell className="flex min-w-0 items-center gap-8 pl-32">
                            <span className="truncate" title={child.name}>
                              {child.name}
                            </span>
                            {child.apart ? (
                              <Button
                                className="flex-none"
                                aria-label={`Same as the group: ${child.name}`}
                                onClick={() => {
                                  rule.mutate({ group: group.id, which: child.which });
                                }}
                              >
                                Same as the group
                              </Button>
                            ) : (
                              <span className="flex-none text-meta text-mute">
                                same as the group
                              </span>
                            )}
                          </Cell>
                          <Cell className="text-mute">{child.week.toLocaleString('en-US')}</Cell>
                          <Cell>
                            <Choice
                              label={child.name}
                              value={child.how}
                              options={hows(group.summary)}
                              onChange={(how) => {
                                rule.mutate({ group: group.id, which: child.which, how });
                              }}
                            />
                          </Cell>
                        </TableRow>
                      ))
                    : []),
                ];
              })}
            </Table>
          </section>
          <div className="flex min-w-0 flex-col gap-16">
            <LastWeek told={told} />
            <Card className="gap-8">
              <SectionLabel as="h2">Limits</SectionLabel>
              <div className="flex items-center gap-16">
                <div className="flex-1">
                  Quiet from 22:00 to 7:00
                  <div className="text-note text-mute">
                    What comes then waits, and arrives as one at 7:00
                  </div>
                </div>
                <Toggle
                  on={told.quiet}
                  label="Quiet from 22:00 to 7:00"
                  onChange={(quiet) => {
                    change.mutate({ quiet });
                  }}
                />
              </div>
              <div>At most, at once, in a day</div>
              <Choice
                label="At most, at once, in a day"
                value={told.at_most}
                options={[
                  [3, '3'],
                  [5, '5'],
                  [10, '10'],
                  [0, 'No limit'],
                ]}
                onChange={(at_most) => {
                  change.mutate({ at_most });
                }}
              />
              <div className="text-note text-mute">Any more go into the summary.</div>
              <div>Daily summary at</div>
              <Choice
                label="Daily summary at"
                value={told.summary_at}
                options={[
                  [8, '8:00'],
                  [13, '13:00'],
                  [18, '18:00'],
                ]}
                onChange={(summary_at) => {
                  change.mutate({ summary_at });
                }}
              />
            </Card>
            <Card className="gap-8">
              <SectionLabel as="h2">What a notification says</SectionLabel>
              <Choice
                label="What a notification says"
                value={told.titles ? 'title' : 'source'}
                options={[
                  ['title', 'Title and source'],
                  ['source', 'Source only'],
                ]}
                onChange={(says) => {
                  change.mutate({ titles: says === 'title' });
                }}
              />
              <p className="text-note text-mute">Notifications reach your iPhone through Apple.</p>
            </Card>
          </div>
        </div>
      )}
    </main>
  );
}
