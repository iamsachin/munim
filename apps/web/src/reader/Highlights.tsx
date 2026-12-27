import { useMutation } from '@tanstack/react-query';
import { Link } from 'react-router';
import { api, reason, sessionOver, type Highlight as HighlightOut } from '../api/client';
import { pageAt } from './book';
import { highlightPlace } from './links';
import { useState } from 'react';
import { ScreenHeader } from '../shell/ScreenHeader';
import { say } from '../shell/Undo';
import { AiBadge, ColourDots, SourceTag, type Colour } from '../ui/atoms';
import { Button } from '../ui/Button';
import { Card } from '../ui/Card';
import { Chip } from '../ui/Chip';
import { Field, Wrong } from '../ui/Field';
import { focusOnMount, Input, TextArea } from '../ui/Input';
import { EmptyState, ErrorState, LoadingRows } from '../ui/States';
import { EMPTY } from './copy';
import {
  day,
  useHighlights,
  useMarkdownOf,
  useNoteHighlight,
  useRemoveHighlight,
  useTagHighlight,
} from './queries';
import { NoteSaid, Quoted } from './Pencil';
import { Tags } from './Tags';
import { hasWords, isNoted } from './units';

/** Which highlights are listed. The iPhone's too (`Noted` there). */
const KINDS = {
  All: () => true,
  'With a note': isNoted,
  Handwritten: (h: HighlightOut) => Boolean(h.ink),
  Spoken: (h: HighlightOut) => isNoted(h) && h.how === 'spoken',
  'In books': (h: HighlightOut) => typeof h.book_id === 'number',
};
type Kind = keyof typeof KINDS;

export function Highlights() {
  const highlights = useHighlights();
  const [kind, setKind] = useState<Kind>('All');
  const [typed, setTyped] = useState('');
  const [colour, setColour] = useState<Colour | null>(null);
  const all = highlights.data;
  const shown = all?.filter(
    (h) => KINDS[kind](h) && hasWords(h, typed) && (!colour || h.colour === colour),
  );
  const sample = useMarkdownOf(shown?.[0]?.id);
  const download = useMutation({
    mutationFn: api.highlightsAsMarkdown,
    onSuccess: ({ markdown }) => {
      const file = URL.createObjectURL(new Blob([markdown], { type: 'text/markdown' }));
      const link = document.createElement('a');
      link.href = file;
      link.download = 'munim-highlights.md';
      link.click();
      setTimeout(() => {
        URL.revokeObjectURL(file);
      }, 60_000);
    },
  });

  return (
    <main className="flex min-h-0 flex-1 flex-col">
      <ScreenHeader title="Highlights">
        {all && all.length > 0 && (
          <>
            {(Object.keys(KINDS) as Kind[]).map((each) => (
              <Chip
                key={each}
                on={kind === each}
                onClick={() => {
                  setKind(each);
                }}
              >
                {each}
              </Chip>
            ))}
            <ColourDots
              label="Colour"
              value={colour}
              onPick={(picked) => {
                // The one it has, pressed again, shows them all.
                setColour(picked === colour ? null : picked);
              }}
            />
            <Input
              type="search"
              size="md"
              className="ml-auto w-240"
              placeholder="Search highlights"
              aria-label="Search highlights"
              value={typed}
              onChange={(e) => {
                setTyped(e.target.value);
              }}
            />
            {shown && shown.length > 0 && (
              <Button
                size="md"
                onClick={() => {
                  download.mutate(shown.map((h) => h.id));
                }}
              >
                Download {shown.length === all.length ? 'all' : shown.length} as Markdown
              </Button>
            )}
          </>
        )}
      </ScreenHeader>
      <div className="flex min-h-0 flex-1 items-start gap-24 overflow-y-auto p-16">
        <div className="flex min-w-0 flex-1 flex-col gap-8">
          <Wrong>
            {download.isError && !sessionOver(download.error) ? reason(download.error) : null}
          </Wrong>
          {highlights.isPending && <LoadingRows what="highlights" rows={3} />}
          {highlights.isError && (
            <ErrorState what="the highlights" onRetry={() => void highlights.refetch()} />
          )}
          {shown?.length === 0 && (
            <EmptyState compact>
              {all?.length === 0
                ? `${EMPTY.highlights} Select text in any article, comment, answer or book to highlight it.`
                : typed.trim()
                  ? 'No highlight has those words.'
                  : colour
                    ? `No highlight here is ${colour}.`
                    : kind === 'In books'
                      ? 'No highlight is in a book.'
                      : kind === 'With a note'
                        ? 'No highlight has a note.'
                        : `No highlight has a ${kind.toLowerCase()} note.`}
            </EmptyState>
          )}
          <HighlightList shown={shown} />
        </div>
        {/* Beside the cards only where they keep a width that is easy to read. */}
        {sample.data && (
          <Card className="w-340 flex-none gap-8 max-xl:hidden">
            <h2 className="text-note font-semibold text-mute">What the Markdown looks like</h2>
            <pre className="font-mono text-code break-words whitespace-pre-wrap">
              {sample.data.markdown}
            </pre>
            <p className="text-meta text-mute">
              One file, grouped by what each came from, with the link back.
            </p>
          </Card>
        )}
      </div>
    </main>
  );
}

/** Puts a highlight's words on the clipboard, and says so in the button. */
export function CopyQuote({ quote, of }: { quote: string; of?: string }) {
  const [copied, setCopied] = useState(false);
  const says = copied ? 'Copied' : 'Copy';
  return (
    <Button
      aria-label={of && `${says}: ${of}`}
      onClick={() => {
        // A browser has no clipboard to offer a page that is not on HTTPS or this computer.
        const written = (navigator.clipboard as Clipboard | undefined)?.writeText(quote);
        (written ?? Promise.reject(new Error())).then(
          () => {
            setCopied(true);
          },
          () => {
            say('Not copied. The browser lets a page copy only over HTTPS.');
          },
        );
      }}
    >
      {says}
    </Button>
  );
}

/** Highlights as cards, each with its note, its tags and where it is from. */
export function HighlightList({ shown }: { shown: readonly HighlightOut[] | undefined }) {
  const setNoteOf = useNoteHighlight();
  const setTagsOf = useTagHighlight();
  const remove = useRemoveHighlight();
  const [editing, setEditing] = useState<number | null>(null);
  const [note, setNote] = useState('');
  const [now] = useState(() => Date.now());

  return (
    <>
      {shown?.map((h) => {
        const key = h.id;
        // Enough of the quote to tell two buttons apart when read aloud.
        const which = h.quote.slice(0, 40) || h.title;
        return (
          <Card key={key} className="max-w-820 gap-8">
            <div className="text-read leading-prose text-pretty">
              <Quoted h={h} />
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
                  <TextArea
                    ref={focusOnMount}
                    rows={note.length > 80 || note.includes('\n') ? 3 : 1}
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
              isNoted(h) && <NoteSaid place={h} />
            )}
            <Tags
              tags={h.tags}
              of={which}
              onChange={(tags) => {
                setTagsOf.mutate({ id: h.id, tags });
              }}
            />
            <div className="flex items-baseline gap-8 text-meta text-mute">
              {/* A passage of an answer is the model's words, and is marked as such. A book's
                  are its author's: it is named, with the page. */}
              {h.source ? (
                <SourceTag src={h.source} icon={h.icon} />
              ) : (
                typeof h.book_id !== 'number' && <AiBadge />
              )}
              <span className="min-w-0 truncate">
                {/* An item's highlight opens the item at it, and a digest's its day; an answer's has
                    no such place. */}
                {highlightPlace(h) === null ? (
                  h.title
                ) : (
                  <Link
                    to={highlightPlace(h) ?? ''}
                    className="text-mute underline-offset-2 hover:text-ink hover:underline"
                  >
                    {h.title}
                  </Link>
                )}{' '}
                {[h.origin, typeof h.at === 'number' && `Page ${String(pageAt(h.at))}`]
                  .filter(Boolean)
                  .map((one) => `· ${String(one)}`)
                  .join(' ')}
              </span>
              <span className="ml-auto">{day(h.created_at, now)}</span>
              {h.quote && <CopyQuote quote={h.quote} of={which} />}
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
