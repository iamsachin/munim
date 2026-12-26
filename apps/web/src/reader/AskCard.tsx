import { useState } from 'react';
import { useNavigate } from 'react-router';
import { AiBadge } from '../ui/atoms';
import { Button } from '../ui/Button';
import { Card } from '../ui/Card';
import { SuggestChip } from '../ui/Chip';
import { Field } from '../ui/Field';
import { Input } from '../ui/Input';
import { useAsk } from './queries';
import { useReader } from './store';
import { sends, showWorth, type AskedWorth } from './Worth';

/**
 * The AI card on an open thread or article. Nothing is summarised automatically: a summary is
 * one question away, and costs tokens only when asked for.
 */
export function AskCard({
  what,
  item,
  worth,
}: {
  what: 'thread' | 'article';
  item: number;
  /** Whether it is worth reading, asked from here and answered above its text. */
  worth: AskedWorth;
}) {
  const stands = worth.data?.status ?? 'none';
  const { update } = useReader();
  const ask = useAsk();
  const navigate = useNavigate();
  const [question, setQuestion] = useState('');

  const send = (q: string) => {
    // An empty question still opens Ask, scoped to this item.
    if (!ask(q, 'Open item', item)) update({ scope: 'Open item', openItem: item });
    void navigate('/ask');
  };

  return (
    <Card tone="ai" compact className="gap-8">
      <div className="flex items-center gap-8 text-label text-accent">
        <AiBadge />
        Ask
      </div>
      <form
        className="flex items-end gap-8"
        onSubmit={(e) => {
          e.preventDefault();
          send(question);
        }}
      >
        <Field label={`Ask about this ${what}`} className="flex-1">
          <Input
            id="item-ask"
            size="md"
            tone="ai"
            aria-label={`Ask about this ${what}`}
            value={question}
            onChange={(e) => {
              setQuestion(e.target.value);
            }}
          />
        </Field>
        <Button type="submit" variant="accent" className="min-h-28 self-end">
          Ask
        </Button>
      </form>
      <div className="flex flex-wrap gap-8">
        {(stands === 'ready' || stands === 'failed') && (
          <SuggestChip onClick={worth.ask}>Is it worth reading?</SuggestChip>
        )}
        {(stands === 'asked' || stands === 'done') && (
          <SuggestChip
            onClick={(event) => {
              showWorth(event.currentTarget);
            }}
          >
            {stands === 'done' ? `${worth.data?.verdict ?? ''}: see why` : 'Reading it…'}
          </SuggestChip>
        )}
        <SuggestChip
          onClick={() => {
            send(`Summarize this ${what}`);
          }}
        >
          Summarize this {what}
        </SuggestChip>
      </div>
      {stands === 'ready' && worth.data && (
        <span className="text-meta text-mute">
          “Is it worth reading?” {sends(worth.data, what).replace(/^S/, 's')}
        </span>
      )}
    </Card>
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
      className="after:rounded-4 after:border after:border-line after:bg-card after:px-4 after:font-mono after:text-code after:content-['A']"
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
