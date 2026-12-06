import { Link } from 'react-router';
import type { ItemDetail } from '../api/client';
import { Button } from '../ui/Button';
import { SectionLabel } from '../ui/atoms';
import { lengthOf } from './progress';
import { useChangeItem, useItems } from './queries';

/**
 * What stands at the end of something read (owner's request, 2026-12-06): that it is finished,
 * the way to take it off Read later if it is there, and the next thing waiting, so that reading
 * goes on without a trip back to a list.
 */
export function Ending({ item }: { item: ItemDetail }) {
  const later = useItems({ show: 'later' });
  const change = useChangeItem();
  const next = later.data?.find((one) => one.id !== item.id);
  return (
    <section
      aria-label="End of this piece"
      className="mb-12 flex max-w-[62ch] flex-col gap-10 rounded-6 border border-line bg-card p-12"
    >
      <div className="flex flex-wrap items-center gap-8">
        <span className="font-semibold">Finished</span>
        <span className="font-mono text-meta text-mute">{lengthOf(item)}</span>
        {item.later_at !== null && (
          <Button
            className="ml-auto"
            disabled={change.isPending}
            onClick={() => {
              change.mutate({ id: item.id, later: false });
            }}
          >
            Done, take it off Read later
          </Button>
        )}
      </div>
      {next && (
        <div className="flex flex-col gap-4">
          <SectionLabel>Next in Read later</SectionLabel>
          <Link
            to={`/stream?item=${String(next.id)}`}
            className="flex items-baseline gap-8 text-ink hover:underline"
          >
            <span className="min-w-0 truncate font-semibold">{next.title}</span>
            <span className="shrink-0 font-mono text-meta text-mute">{lengthOf(next)}</span>
          </Link>
        </div>
      )}
    </section>
  );
}
