import { useQuery } from '@tanstack/react-query';
import { api, reason } from '../api/client';
import { SectionLabel } from '../ui/atoms';
import { Button } from '../ui/Button';

/** What a word means, as Wiktionary has it: the word, then the one it is a form of. */
export function LookUp({ word, onAsk }: { word: string; onAsk: () => void }) {
  const found = useQuery({
    queryKey: ['word', word],
    queryFn: () => api.lookUp(word),
    staleTime: Infinity,
  });
  return (
    <div
      role="dialog"
      aria-label={`Meaning of ${word}`}
      className="flex max-h-320 w-360 flex-col gap-16 overflow-y-auto rounded-8 border border-line bg-panel p-16 text-ink"
    >
      {found.isPending && <p role="status">Looking up “{word}”…</p>}
      {found.isError && <p role="alert">{reason(found.error)}</p>}
      {found.data?.length === 0 && <p>Wiktionary has no entry for “{word}”.</p>}
      {found.data?.map(({ word: head, entries }) => (
        <section key={head} className="flex flex-col gap-8">
          <h3 className="text-title font-semibold">{head}</h3>
          {entries.map(({ kind, meanings }, n) => (
            <div key={n} className="flex flex-col gap-4">
              <SectionLabel>{kind}</SectionLabel>
              <ol className="flex list-decimal flex-col gap-4 pl-24 leading-prose">
                {meanings.map((meaning, k) => (
                  <li key={k}>{meaning}</li>
                ))}
              </ol>
            </div>
          ))}
        </section>
      ))}
      <div className="flex items-center gap-8">
        <Button variant="ai" onClick={onAsk}>
          Ask what it means here
        </Button>
        {found.data && found.data.length > 0 && (
          <a
            href={`https://en.wiktionary.org/wiki/${encodeURIComponent(found.data[0]?.word ?? word)}`}
            target="_blank"
            rel="noreferrer"
            className="ml-auto text-meta text-mute"
          >
            From Wiktionary
          </a>
        )}
      </div>
    </div>
  );
}
