import { keepPreviousData, useQuery } from '@tanstack/react-query';
import { useState } from 'react';
import { api, reason, type MuteIn } from '../api/client';
import { SourceTag } from '../ui/atoms';
import { Button } from '../ui/Button';
import { Chip } from '../ui/Chip';
import { Field } from '../ui/Field';
import { Input } from '../ui/Input';
import { EmptyState, ErrorState, LoadingRows } from '../ui/States';
import { Cell, Table, TableHeader, TableRow, Th } from '../ui/Table';
import { useMuting } from './Muting';
import { useSettled } from './queries';

const KINDS: Record<MuteIn['kind'], { chip: string; label: string; hint: string; is: string }> = {
  word: {
    chip: 'Word or phrase',
    label: 'Hide titles with',
    hint: 'Whole words, in any case',
    is: 'Word in a title',
  },
  site: {
    chip: 'Site',
    label: 'Hide everything from',
    hint: 'Its address, such as example.com',
    is: 'Site',
  },
  person: {
    chip: 'Person',
    label: 'Hide posts by',
    hint: 'Their name as it is shown on an item',
    is: 'Person',
  },
};
const items = (n: number) => `${n.toLocaleString('en-US')} ${n === 1 ? 'item' : 'items'}`;

/**
 * What the owner never wants to see, and what that hid (owner's request, mocked and approved
 * 2026-12-25). Hidden is not deleted: unmuting brings all of it back, and one item can be
 * shown in spite of its mute.
 */
export function Muted() {
  const muted = useQuery({ queryKey: ['mutes'], queryFn: api.mutes, refetchInterval: 60_000 });
  const [kind, setKind] = useState<MuteIn['kind']>('word');
  const [name, setName] = useState('');
  const [missing, setMissing] = useState(false);
  const muting = useMuting(() => {
    setName('');
  });
  const typed = useSettled(name.trim(), 250);
  const trial = useQuery({
    queryKey: ['mutes', 'trial', kind, typed],
    queryFn: () => api.tryMute({ kind, name: typed }),
    enabled: typed !== '',
    placeholderData: keepPreviousData,
  });
  const told = KINDS[kind];
  return (
    <main className="flex min-h-0 flex-1 flex-col overflow-y-auto">
      <title>Muted · Munim</title>
      <div className="flex flex-wrap items-center gap-x-16 gap-y-8 border-b border-line px-16 py-16">
        <h1 className="text-title font-semibold">Muted</h1>
        {muted.data && (
          <span className="text-note text-mute">
            {items(muted.data.week)} hidden in the last week
          </span>
        )}
      </div>
      <form
        className="flex flex-col gap-16 border-b border-rule p-16"
        onSubmit={(e) => {
          e.preventDefault();
          setMissing(!name.trim());
          if (!name.trim()) return;
          muting.mute({ kind, name });
        }}
      >
        <p className="max-w-[60ch] text-mute">
          Muted items leave every list, Today and the Digest. They are hidden, not deleted. What you
          saved, tagged, highlighted or put on Read later always stays.
        </p>
        <div role="group" aria-label="What to mute" className="flex gap-8">
          {(Object.keys(KINDS) as MuteIn['kind'][]).map((one) => (
            <Chip
              key={one}
              on={one === kind}
              onClick={() => {
                setKind(one);
                setMissing(false);
                muting.forget();
              }}
            >
              {KINDS[one].chip}
            </Chip>
          ))}
        </div>
        <div className="flex items-end gap-8">
          <Field
            label={told.label}
            hint={told.hint}
            error={missing ? 'Type what to hide first.' : muting.problem}
            className="w-320"
          >
            <Input
              size="md"
              value={name}
              onChange={(e) => {
                setName(e.target.value);
                setMissing(false);
                muting.forget();
              }}
            />
          </Field>
          <Button type="submit" variant="primary">
            Mute
          </Button>
        </div>
        <p role="status" className="text-mute">
          {!typed
            ? 'Type something to see what it would hide.'
            : trial.isError
              ? reason(trial.error)
              : trial.data && `This would have hidden ${items(trial.data.week)} last week.`}
        </p>
      </form>
      {muted.isPending && <LoadingRows what="what is muted" />}
      {muted.isError && <ErrorState what="what is muted" onRetry={() => void muted.refetch()} />}
      {muted.data && (
        <div className="grid flex-1 grid-cols-2 items-stretch">
          <div className="border-r border-line">
            <Table label="Muted">
              <TableHeader className="grid-cols-[minmax(0,1fr)_80px_80px]">
                <Th>Muted</Th>
                <Th>Last week</Th>
                <Th>
                  <span className="sr-only">Unmute</span>
                </Th>
              </TableHeader>
              {muted.data.mutes.map((mute) => (
                <TableRow
                  key={mute.id}
                  hover={false}
                  className="grid-cols-[minmax(0,1fr)_80px_80px] items-center"
                >
                  <Cell className="flex min-w-0 flex-col">
                    <span className="truncate font-semibold" title={mute.name}>
                      {mute.name}
                    </span>
                    <span className="text-meta text-mute">{KINDS[mute.kind].is}</span>
                  </Cell>
                  <Cell className="text-mute">{mute.week} hidden</Cell>
                  <Cell>
                    <Button
                      aria-label={`Unmute ${mute.name}`}
                      onClick={() => {
                        muting.unmute(mute);
                      }}
                    >
                      Unmute
                    </Button>
                  </Cell>
                </TableRow>
              ))}
            </Table>
            {muted.data.mutes.length === 0 && <EmptyState compact>Nothing is muted.</EmptyState>}
          </div>
          <div className="min-w-0">
            <Table label="Hidden lately">
              <TableHeader className="grid-cols-[24px_minmax(0,1fr)_80px]">
                <Th>
                  <span className="sr-only">Source</span>
                </Th>
                <Th>Hidden lately</Th>
                <Th>
                  <span className="sr-only">Show it</span>
                </Th>
              </TableHeader>
              {muted.data.lately.map((item) => (
                <TableRow
                  key={item.id}
                  hover={false}
                  className="grid-cols-[24px_minmax(0,1fr)_80px] items-center"
                >
                  <Cell>
                    <SourceTag src={item.source} icon={item.icon} />
                  </Cell>
                  <Cell className="flex min-w-0 flex-col">
                    <span className="truncate" title={item.title}>
                      {item.title}
                    </span>
                    <span className="truncate text-meta text-mute">Hidden by {item.by}</span>
                  </Cell>
                  <Cell>
                    <Button
                      aria-label={`Show it: ${item.title}`}
                      onClick={() => {
                        muting.showItem(item.id);
                      }}
                    >
                      Show it
                    </Button>
                  </Cell>
                </TableRow>
              ))}
            </Table>
            {muted.data.lately.length === 0 && (
              <EmptyState compact>Nothing was hidden in the last week.</EmptyState>
            )}
          </div>
        </div>
      )}
    </main>
  );
}
