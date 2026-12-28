import type { ReactNode } from 'react';
import { useNavigate } from 'react-router';
import { Button } from '../ui/Button';
import { AskField } from './AskField';
import { useAsk } from './queries';
import { useReader } from './store';
import { showWorth, type AskedWorth } from './Worth';

/** A ready-made question, on a line of its own. */
function Row({
  onClick,
  cost,
  children,
}: {
  onClick: (event: React.MouseEvent<HTMLButtonElement>) => void;
  /** What pressing it sends to a model. */
  cost?: string;
  children: string;
}) {
  return (
    <button
      type="button"
      onClick={onClick}
      className="flex min-h-36 w-full cursor-pointer flex-wrap items-center gap-x-8 border-t border-line text-left text-note font-semibold first:border-t-0 hover:text-ai"
    >
      {children}
      {cost && <Cost>{cost}</Cost>}
    </button>
  );
}
const Cost = ({ children }: { children: ReactNode }) => (
  <span className="ml-auto text-meta font-normal text-mute">{children}</span>
);

/**
 * What can be asked of a model about an open thread or article. It is the owner's to type in,
 * so it has neither AI's ground nor its badge. Nothing is summarised automatically: a summary
 * is one question away, and costs tokens only when asked for.
 */
export function AskCard({
  what,
  item,
  worth,
}: {
  what: 'thread' | 'article';
  item: number;
  /** Whether it is worth reading, asked from here and answered above its text. Null where it is
   *  asked beside what it is about. */
  worth: AskedWorth | null;
}) {
  const stands = worth?.data?.status ?? 'none';
  const { update } = useReader();
  const ask = useAsk();
  const navigate = useNavigate();

  const send = (q: string) => {
    // An empty question still opens Ask, scoped to this item.
    if (!ask(q, 'Open item', item)) update({ scope: 'Open item', openItem: item });
    void navigate('/ask');
    return true;
  };

  return (
    <div className="flex flex-col gap-4">
      <AskField id="item-ask" label={`Ask about this ${what}`} onAsk={send} />
      <div>
        {(stands === 'ready' || stands === 'failed') && worth?.data && (
          <Row
            onClick={worth.ask}
            cost={`Sends ${worth.data.words.toLocaleString('en')} words, about ${worth.data.tokens.toLocaleString('en')} tokens`}
          >
            Is it worth reading?
          </Row>
        )}
        {(stands === 'asked' || stands === 'done') && (
          <Row
            onClick={(event) => {
              showWorth(event.currentTarget);
            }}
          >
            {stands === 'done' ? `${worth?.data?.verdict ?? ''}: see why` : 'Reading it…'}
          </Row>
        )}
        <Row
          onClick={() => {
            send(`Summarize this ${what}`);
          }}
        >
          {`Summarize this ${what}`}
        </Row>
      </div>
    </div>
  );
}

/**
 * Shows and hides the AI card, from the header of the pane the item is read in. The card is
 * hidden until asked for (owner's decision): most items are only read.
 */
export function AiToolsButton({ ai }: { ai: { shown: boolean; toggle: () => void } }) {
  return (
    <Button
      // Its key is drawn by CSS, as a key cap: written as text it would not be in the name above.
      className="aria-pressed:border-ai! after:rounded-4 after:border after:border-line after:bg-card after:px-4 after:font-mono after:text-code after:content-['A']"
      aria-label="AI tools"
      title="AI tools"
      aria-pressed={ai.shown}
      aria-keyshortcuts="a"
      onClick={ai.toggle}
    >
      AI
    </Button>
  );
}
