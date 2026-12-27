import { useState } from 'react';
import { Button } from '../ui/Button';
import { Field } from '../ui/Field';

/** A question to a model, with the button that sends it inside its edge. */
export function AskField({
  id,
  label,
  name = label,
  start = '',
  onAsk,
}: {
  id?: string;
  label: string;
  /** What it is called when read out, where the label alone does not say. */
  name?: string;
  /** What it holds to begin with. */
  start?: string;
  /** Whether it was sent, which empties the field. */
  onAsk: (question: string) => boolean;
}) {
  const [question, setQuestion] = useState(start);
  return (
    <form
      onSubmit={(e) => {
        e.preventDefault();
        if (onAsk(question)) setQuestion('');
      }}
    >
      <Field label={label}>
        <span className="flex items-center rounded-8 border border-dim bg-bg p-4 focus-within:border-ai">
          <input
            id={id}
            aria-label={name}
            value={question}
            onChange={(e) => {
              setQuestion(e.target.value);
            }}
            className="min-w-0 flex-1 bg-transparent px-8 text-note outline-none"
          />
          <Button type="submit" variant="ai">
            Ask
          </Button>
        </span>
      </Field>
    </form>
  );
}
