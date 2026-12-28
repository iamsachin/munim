import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { useState } from 'react';
import { api, reason, sessionOver } from '../api/client';
import { Kbd, SourceTag } from '../ui/atoms';
import { Button, buttonClass } from '../ui/Button';
import { cx } from '../ui/cx';
import { Wrong } from '../ui/Field';
import { Modal } from '../ui/Modal';
import { Blocks } from './Blocks';
import { lengthOf } from './progress';
import { marksFor } from './units';
import { sends, useWorth, withWorth, WorthCard } from './Worth';

type To = 'saved' | 'later';

/**
 * A link's page, to read before deciding what to do with it (owner's request, approved
 * 2026-12-07; not in the handoff): its article over the screen the link was pressed on, as the
 * server fetched and cleaned it. Nothing is kept unless Save or Read later is pressed, and
 * then the page is not fetched again. Its words are not an item's, so nothing in them can be
 * highlighted.
 */
export function LinkPreview({ href, onClose }: { href: string; onClose: () => void }) {
  return (
    <Modal label="Preview" onClose={onClose}>
      <PagePreview
        href={href}
        onClose={onClose}
        className="max-h-full w-full max-w-680 rounded-8 border border-line"
      />
    </Modal>
  );
}

/** A page that is not kept, with what can be done with it: in the box above, or beside a list. */
export function PagePreview({
  href,
  onClose,
  className,
}: {
  href: string;
  onClose: () => void;
  className?: string;
}) {
  const queries = useQueryClient();
  const page = useQuery({
    queryKey: ['preview', href],
    queryFn: () => api.previewPage(href),
    retry: false,
  });
  const worth = useWorth(page.data && { url: href });
  const stands = worth.data?.status;
  const [kept, setKept] = useState<readonly To[]>([]);
  const keep = useMutation({
    mutationFn: (to: To) => api.savePage(href, to),
    onSuccess: (_, to) => {
      setKept((before) => [...before, to]);
      return Promise.all(
        ['items', 'counts'].map((key) => queries.invalidateQueries({ queryKey: [key] })),
      );
    },
  });
  const none = page.isError && !sessionOver(page.error);
  const keeps = (to: To, name: string, done: string) => (
    <Button
      className={kept.includes(to) ? 'font-semibold' : undefined}
      onClick={() => {
        if (!kept.includes(to)) keep.mutate(to);
      }}
    >
      {kept.includes(to) ? done : name}
    </Button>
  );

  return (
    <div className={cx('flex min-h-0 flex-col bg-panel', className)}>
      <div className="flex flex-col gap-8 border-b border-line px-24 py-16">
        <div className="flex items-start gap-8">
          {page.data && <SourceTag src="WEB" icon={page.data.icon} />}
          <div className="flex min-w-0 flex-1 flex-col gap-2">
            {page.data ? (
              <>
                <h2 className="text-title leading-title font-semibold text-pretty">
                  {page.data.page.title}
                </h2>
                <span className="text-meta text-mute">
                  {page.data.page.site} · {lengthOf(page.data)}
                </span>
              </>
            ) : (
              <>
                <span className="text-meta break-all text-mute">{href}</span>
                {page.isPending && <span className="text-mute">Fetching the page…</span>}
              </>
            )}
          </div>
          <Button onClick={onClose}>
            Close <Kbd aria-hidden="true">Esc</Kbd>
          </Button>
        </div>
        <div className="flex items-center gap-8">
          {/* Opened at once: it was already asked what to do with this link. */}
          <a href={href} target="_blank" rel="noreferrer" data-direct className={buttonClass()}>
            Open
          </a>
          {!none && keeps('saved', 'Save', 'Saved')}
          {!none && keeps('later', 'Read later', 'In Read later')}
          {worth.data && (stands === 'ready' || stands === 'failed') && (
            <Button variant="ai" title={sends(worth.data, 'page')} onClick={worth.ask}>
              Is it worth reading?
            </Button>
          )}
          <Wrong>{keep.isError && !sessionOver(keep.error) ? reason(keep.error) : null}</Wrong>
        </div>
      </div>
      <div className="overflow-y-auto p-24">
        {page.isPending && (
          // Lines where its words will be, as a linked page that is on its way has.
          <div
            role="status"
            aria-label="Fetching the page"
            className="flex flex-col gap-8 motion-safe:animate-pulse"
          >
            <span className="h-10 w-2/5 rounded-4 bg-line" />
            <span className="h-10 w-full rounded-4 bg-line" />
            <span className="h-10 w-4/5 rounded-4 bg-line" />
            <span className="h-10 w-full rounded-4 bg-line" />
            <span className="h-10 w-3/5 rounded-4 bg-line" />
          </div>
        )}
        <Wrong>{none ? reason(page.error) : null}</Wrong>
        {page.data && (
          <div className="flex flex-col gap-16">
            <WorthCard worth={worth} />
            <Blocks
              blocks={page.data.page.blocks}
              marks={withWorth(marksFor([page.data.page.blocks], [], []), worth)[0]}
            />
          </div>
        )}
      </div>
    </div>
  );
}
