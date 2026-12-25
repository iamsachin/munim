import { useState } from 'react';
import { Link, useParams } from 'react-router';
import { reason, sessionOver } from '../api/client';
import { ScreenHeader } from '../shell/ScreenHeader';
import { Button, buttonClass } from '../ui/Button';
import { Field } from '../ui/Field';
import { Input } from '../ui/Input';
import { Older, useOlder } from '../ui/Older';
import { EmptyState, ErrorState, LoadingRows } from '../ui/States';
import { Table } from '../ui/Table';
import { EMPTY } from './copy';
import { useMatches, useSetWatch, useWatches } from './queries';
import { KINDS, MatchRow } from './Watches';

/** The form that changes a watch's words. What it has found so far stays. */
function Rename({ id, name, onDone }: { id: number; name: string; onDone: () => void }) {
  const set = useSetWatch();
  const [draft, setDraft] = useState(name);
  const [missing, setMissing] = useState(false);
  return (
    <form
      className="flex items-end gap-8 border-b border-rule px-16 py-16"
      onSubmit={(e) => {
        e.preventDefault();
        setMissing(!draft.trim());
        if (draft.trim()) set.mutate({ id, name: draft.trim() }, { onSuccess: onDone });
      }}
    >
      <Field
        label="Watch for"
        hint="What it has found stays. The new words are looked for in the past week too."
        className="w-420"
        error={
          missing
            ? 'Type what to watch for'
            : set.isError && !sessionOver(set.error)
              ? reason(set.error)
              : null
        }
      >
        <Input
          aria-label="Watch for"
          // The owner pressed Edit to type here.
          // eslint-disable-next-line jsx-a11y/no-autofocus
          autoFocus
          maxLength={100}
          value={draft}
          onChange={(e) => {
            setDraft(e.target.value);
            setMissing(false);
            set.reset();
          }}
        />
      </Field>
      <Button type="submit" variant="primary" compact disabled={set.isPending}>
        Save watch
      </Button>
      <Button onClick={onDone}>Cancel</Button>
    </form>
  );
}

/**
 * One watch: everything it has found, whether or not it is on, and the way to change its words
 * (owner's request, approved 2026-12-25). Reached by its name on Watches.
 */
export function WatchScreen() {
  const id = Number(useParams().id);
  const watches = useWatches();
  const watch = watches.data?.watches.find((w) => w.id === id);
  const older = useOlder(20, String(id));
  const matches = useMatches(id, older.limit);
  const [editing, setEditing] = useState(false);
  const [now] = useState(() => Date.now());

  return (
    <main className="flex min-h-0 flex-1 flex-col overflow-y-auto">
      <ScreenHeader title={watch?.name ?? 'Watch'}>
        {watch && (
          <span className="text-meta text-mute">
            {KINDS[watch.kind].name} · {watch.week} this week · {watch.total} in all
            {!watch.on && ' · off'}
          </span>
        )}
        <span className="ml-auto flex gap-8">
          {watch && !editing && (
            <Button
              onClick={() => {
                setEditing(true);
              }}
            >
              Edit watch
            </Button>
          )}
          <Link to="/watches" className={buttonClass()}>
            All watches
          </Link>
        </span>
      </ScreenHeader>
      {watch && editing && (
        <Rename
          key={watch.id}
          id={watch.id}
          name={watch.name}
          onDone={() => {
            setEditing(false);
          }}
        />
      )}
      {watches.isSuccess && !watch ? (
        <EmptyState>This watch has been removed.</EmptyState>
      ) : (
        <>
          <Table label="Matches">
            {matches.data?.map((m) => (
              <MatchRow key={m.item_id} match={m} now={now} />
            ))}
          </Table>
          <Older older={older} held={matches.data?.length} busy={matches.isFetching} />
          {matches.isPending && <LoadingRows what="its matches" />}
          {matches.isError && (
            <ErrorState what="its matches" onRetry={() => void matches.refetch()} />
          )}
          {matches.data?.length === 0 && <EmptyState>{EMPTY.matches}</EmptyState>}
        </>
      )}
    </main>
  );
}
