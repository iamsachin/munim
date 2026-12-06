import { Link } from 'react-router';
import { itemPlace } from './links';
import { useState } from 'react';
import { ScreenHeader } from '../shell/ScreenHeader';
import { AiBadge, Highlight, SourceTag } from '../ui/atoms';
import { Button } from '../ui/Button';
import { Card } from '../ui/Card';
import { Field } from '../ui/Field';
import { focusOnMount, Input } from '../ui/Input';
import { EmptyState, ErrorState, LoadingRows } from '../ui/States';
import { EMPTY } from './copy';
import {
  day,
  useHighlights,
  useNoteHighlight,
  useRemoveHighlight,
  useTagHighlight,
} from './queries';
import { Tags } from './Tags';

export function Highlights() {
  return (
    <main className="flex min-h-0 flex-1 flex-col">
      <ScreenHeader title="Highlights">
        <span className="text-note text-mute">
          Select text in any article, comment or answer to highlight it.
        </span>
      </ScreenHeader>
      <div className="flex min-h-0 flex-1 flex-col gap-8 overflow-y-auto p-16">
        <HighlightCards />
      </div>
    </main>
  );
}

/**
 * The highlights as cards: all of them, or with `tag` the ones that have it, which is how a
 * tag's own screen shows them (and then it says nothing when there are none).
 */
export function HighlightCards({ tag }: { tag?: string }) {
  const highlights = useHighlights();
  const setNoteOf = useNoteHighlight();
  const setTagsOf = useTagHighlight();
  const remove = useRemoveHighlight();
  const [editing, setEditing] = useState<number | null>(null);
  const [note, setNote] = useState('');
  const [now] = useState(() => Date.now());
  const shown = highlights.data?.filter((h) => tag === undefined || h.tags.includes(tag));

  return (
    <>
      {highlights.isPending && <LoadingRows what="highlights" rows={3} />}
      {highlights.isError && (
        <ErrorState what="the highlights" onRetry={() => void highlights.refetch()} />
      )}
      {tag === undefined && shown?.length === 0 && (
        <EmptyState compact>{EMPTY.highlights}</EmptyState>
      )}
      {shown?.map((h) => {
        const key = h.id;
        // Enough of the quote to tell two buttons apart when read aloud.
        const which = h.quote.slice(0, 40);
        return (
          <Card key={key} className="max-w-820 gap-8">
            <div className="text-read leading-prose text-pretty">
              <Highlight>{h.quote}</Highlight>
            </div>
            {editing === key ? (
              <form
                className="flex items-end gap-8"
                onSubmit={(e) => {
                  e.preventDefault();
                  setNoteOf.mutate({ id: h.id, note });
                  setEditing(null);
                }}
              >
                <Field label="Note" className="flex-1">
                  <Input
                    ref={focusOnMount}
                    size="md"
                    aria-label="Note"
                    value={note}
                    onChange={(e) => {
                      setNote(e.target.value);
                    }}
                  />
                </Field>
                <Button type="submit" size="md">
                  Save note
                </Button>
                <Button
                  size="md"
                  onClick={() => {
                    setEditing(null);
                  }}
                >
                  Cancel
                </Button>
              </form>
            ) : (
              h.note && <div className="break-words text-mute">Note: {h.note}</div>
            )}
            <Tags
              tags={h.tags}
              of={which}
              onChange={(tags) => {
                setTagsOf.mutate({ id: h.id, tags });
              }}
            />
            <div className="flex items-baseline gap-8 text-meta text-mute">
              {/* A passage of an answer is the model's words, and is marked as such. */}
              {h.source ? <SourceTag src={h.source} icon={h.icon} /> : <AiBadge />}
              <span className="min-w-0 truncate">
                {/* An item's highlight opens the item at it; an answer's has no such place. */}
                {h.item_id === null ? (
                  h.title
                ) : (
                  <Link
                    to={itemPlace(h.item_id, h.quote, h.reply)}
                    className="text-mute underline-offset-2 hover:text-ink hover:underline"
                  >
                    {h.title}
                  </Link>
                )}{' '}
                · {h.origin}
              </span>
              <span className="ml-auto">{day(h.created_at, now)}</span>
              <Button
                aria-label={`${h.note ? 'Edit' : 'Add'} note: ${which}`}
                onClick={() => {
                  setNote(h.note);
                  setEditing(key);
                }}
              >
                {h.note ? 'Edit' : 'Add'} note
              </Button>
              <Button
                aria-label={`Remove: ${which}`}
                onClick={() => {
                  remove.mutate(h.id);
                }}
              >
                Remove
              </Button>
            </div>
          </Card>
        );
      })}
    </>
  );
}
