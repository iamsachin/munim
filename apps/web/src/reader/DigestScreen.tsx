import { useMemo, useState } from 'react';
import { useSearchParams } from 'react-router';
import { reason, sessionOver, type Digests } from '../api/client';
import { ScreenHeader } from '../shell/ScreenHeader';
import { AiBadge } from '../ui/atoms';
import { Button } from '../ui/Button';
import { AiSheet } from '../ui/Card';
import { Chip } from '../ui/Chip';
import { Wrong } from '../ui/Field';
import { Cited } from './Cited';
import { EmptyState, ErrorState, LoadingRows } from '../ui/States';
import { Toggle } from '../ui/Toggle';
import { DIGEST_OFF, EMPTY } from './copy';
import { Marked } from './Marked';
import { PencilLines } from './Pencil';
import {
  isWriting,
  useDigest,
  useDigests,
  useSetDigests,
  useHighlights,
  useWriteAgain,
} from './queries';
import { hasLines, lineMarks, type Marks } from './units';

const KINDS = ['Daily', 'Weekly'] as const;
const DATE = new Intl.DateTimeFormat('en-GB', { weekday: 'long', day: 'numeric', month: 'long' });
const WEEK = new Intl.DateTimeFormat('en-GB', { day: 'numeric', month: 'long' });

// How many earlier ones are offered at a time.
const WEEK_OF = 7;
const SHORT = new Intl.DateTimeFormat('en-GB', { weekday: 'short', day: 'numeric' });
const LONG_AGO = new Intl.DateTimeFormat('en-GB', { day: 'numeric', month: 'short' });

/** A digest's day as its chip says it: "Today", "Wed 24", and a week or more back "14 Dec". */
export function dayName(iso: string, weekly: boolean, today: string): string {
  const day = new Date(`${iso}T12:00:00`);
  if (weekly) day.setDate(day.getDate() - 6);
  else if (iso === today) return 'Today';
  const days = (new Date(`${today}T12:00:00`).getTime() - day.getTime()) / 864e5;
  return (weekly || days > 6.5 ? LONG_AGO : SHORT).format(day);
}

/**
 * What a digest is headed: its day, or for a weekly one the Monday its week began. The day is
 * the owner's own date, so it is read at noon: no time zone can move it to another day.
 */
export function digestTitle(digest: NonNullable<Digests['daily']>): string {
  const day = new Date(`${digest.day}T12:00:00`);
  if (digest.kind === 'daily') return DATE.format(day);
  day.setDate(day.getDate() - 6);
  return `Week of ${WEEK.format(day)}`;
}

const Part = ({ text, marks }: { text: string; marks: Marks | undefined }) => (
  <Marked text={text} marked={marks?.marked ?? []} pencilled={marks?.pencilled} found={[]} />
);

/**
 * The latest daily or weekly digest, or an earlier one: what came in, written up by the model chosen for Digest,
 * with the items it is about. The worker writes it; nothing is written until the owner
 * switches Digest on here.
 */
export function DigestScreen() {
  // A highlight made in one leads to it by its kind and its day.
  const [params] = useSearchParams();
  const [kind, setKind] = useState<(typeof KINDS)[number]>(
    params.get('kind') === 'weekly' ? 'Weekly' : 'Daily',
  );
  const digests = useDigests();
  const set = useSetDigests();
  const again = useWriteAgain();
  // An earlier day's, if one was chosen; otherwise the latest.
  const [chosen, setChosen] = useState(params.get('day') ?? undefined);
  const latest = kind === 'Daily' ? digests.data?.daily : digests.data?.weekly;
  const days = (kind === 'Daily' ? digests.data?.daily_days : digests.data?.weekly_days) ?? [];
  const [most, setMost] = useState(WEEK_OF);
  const day = chosen ?? latest?.day;
  // The latest came with the list: only one that was chosen, or tried again, is asked for.
  const earlier = useDigest(kind === 'Daily' ? 'daily' : 'weekly', chosen);
  const digest = earlier.data ?? (day === latest?.day ? latest : undefined);
  const highlights = useHighlights();
  // Its parts are numbered as an item's are, so words in them can be marked: its lead, then the
  // heading and the text of each section.
  const parts = useMemo(
    () =>
      digest ? [digest.lead, ...digest.sections.flatMap(({ head, text }) => [head, text])] : [],
    [digest],
  );
  const marks = useMemo(() => {
    const own = highlights.data?.filter((h) => h.digest_id === digest?.id) ?? [];
    return parts.map((text, unit) => lineMarks(text, unit, own));
  }, [parts, highlights.data, digest?.id]);
  const [today] = useState(() => new Date().toLocaleDateString('en-CA'));

  return (
    <main className="flex min-h-0 flex-1 flex-col">
      <ScreenHeader title="Digest">
        {KINDS.map((k) => (
          <Chip
            key={k}
            on={kind === k}
            onClick={() => {
              setKind(k);
              setChosen(undefined);
              setMost(WEEK_OF);
              again.reset();
            }}
          >
            {k}
          </Chip>
        ))}
        {digests.data && (
          <label className="ml-16 flex items-center gap-8">
            <Toggle
              label="Write digests"
              on={digests.data.on}
              onChange={(on) => {
                set.mutate(on);
              }}
            />
            <span>
              <span className="font-semibold">Write digests</span>{' '}
              <span className="text-mute">Daily at 7:00, weekly on Sunday</span>
            </span>
          </label>
        )}
      </ScreenHeader>
      {/* The words keep a width that is easy to read; the sections stand two abreast where
          there is room (owner's request, 2026-12-06, after the right half stood empty), read
          across and then down, so nothing is scrolled back up for. */}
      <div className="@container flex min-h-0 flex-1 flex-col gap-16 overflow-y-auto px-16 py-24 *:max-w-760">
        {days.length > 1 && (
          <div role="group" aria-label="Earlier digests" className="flex flex-wrap gap-8">
            {days.slice(0, most).map((one) => (
              <Chip
                key={one}
                on={one === day}
                onClick={() => {
                  setChosen(one);
                  again.reset();
                }}
              >
                {dayName(one, kind === 'Weekly', today)}
              </Chip>
            ))}
            {days.length > most && (
              <Button
                onClick={() => {
                  setMost(most + WEEK_OF);
                }}
              >
                Show older
              </Button>
            )}
          </div>
        )}
        {(digests.isPending || (chosen && !digest && earlier.isPending)) && (
          <LoadingRows what="the digest" rows={4} />
        )}
        {!digest && earlier.isError && (
          <ErrorState what="that digest" onRetry={() => void earlier.refetch()} />
        )}
        {digests.isError && <ErrorState what="the digest" onRetry={() => void digests.refetch()} />}
        {set.isError && (
          <div role="alert" className="text-note text-a3">
            That could not be changed. Try again.
          </div>
        )}
        {digests.data && !latest && (
          <EmptyState compact>{digests.data.on ? EMPTY.digest : DIGEST_OFF}</EmptyState>
        )}
        {digest && (
          <div
            data-highlight-digest={`${digest.kind}/${digest.day}`}
            className="relative flex max-w-1600! flex-col gap-16 *:max-w-760"
          >
            {marks.some(hasLines) && <PencilLines marks={marks} />}
            <div className="flex flex-col gap-8">
              <h2 className="text-headline leading-headline font-semibold">
                {digestTitle(digest)}
              </h2>
              {digest.problem ? (
                <>
                  <p className="max-w-[60ch] text-read leading-prose text-pretty text-a3">
                    {digest.problem}
                  </p>
                  {digest.again && (
                    <div className="flex flex-wrap items-center gap-8">
                      <Button
                        size="md"
                        disabled={again.isPending}
                        onClick={() => {
                          setChosen(digest.day);
                          again.mutate(digest);
                        }}
                      >
                        Try again
                      </Button>
                      <span className="text-note text-mute">
                        This asks the model again, which costs tokens.
                      </span>
                    </div>
                  )}
                  <Wrong>
                    {again.isError && !sessionOver(again.error) ? reason(again.error) : null}
                  </Wrong>
                </>
              ) : isWriting(digest) ? (
                <p role="status" className="text-read leading-prose text-mute">
                  Writing it now.
                </p>
              ) : (
                <AiSheet>
                  <div className="flex items-center gap-8">
                    <AiBadge />
                    <span className="text-meta text-mute">Written from your stream</span>
                  </div>
                  <div data-unit={0} className="max-w-[60ch] text-read leading-prose text-pretty">
                    <Part text={digest.lead} marks={marks[0]} />
                  </div>
                </AiSheet>
              )}
            </div>
            <div className="grid max-w-1600! items-start gap-x-24 gap-y-16 @4xl:grid-cols-2">
              {digest.sections.map((section, n) => (
                <AiSheet
                  key={n}
                  under={
                    section.cites.length > 0 &&
                    section.cites.map((cite, i) => <Cited key={i} cite={cite} />)
                  }
                >
                  <h3 data-unit={1 + 2 * n} className="font-semibold">
                    <Part text={section.head} marks={marks[1 + 2 * n]} />
                  </h3>
                  <div
                    data-unit={2 + 2 * n}
                    className="max-w-[60ch] text-prose leading-prose text-pretty"
                  >
                    <Part text={section.text} marks={marks[2 + 2 * n]} />
                  </div>
                </AiSheet>
              ))}
            </div>
            {!digests.data?.on && <EmptyState compact>{DIGEST_OFF}</EmptyState>}
          </div>
        )}
      </div>
    </main>
  );
}
