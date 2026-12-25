import { useState } from 'react';
import { Button } from './Button';

/**
 * How much of a long list is asked for: a step, and another each time the owner asks for older
 * ones. It starts again with each `list`. `ask` is what to send: nothing until there is more
 * than the first step to ask for, which is what the server gives of its own accord.
 */
export function useOlder(step: number, list = '') {
  const [more, setMore] = useState({ list, limit: step });
  const limit = more.list === list ? more.limit : step;
  return {
    limit,
    ask: limit === step ? undefined : limit,
    show: () => {
      setMore({ list, limit: limit + step });
    },
  };
}

/** The end of a list that has older things than it shows: it says where it stops. */
export function Older({
  older,
  held,
  noun = '',
  busy,
}: {
  older: ReturnType<typeof useOlder>;
  /** How many the server gave: as many as were asked for means there may be more. */
  held: number | undefined;
  /** What they are, where the list does not make it plain ("lines"). */
  noun?: string;
  busy: boolean;
}) {
  if (held === undefined || held < older.limit) return null;
  return (
    <div className="flex items-center justify-between gap-8 px-16 py-8">
      <span className="text-meta text-mute">
        Showing the newest {older.limit}
        {noun && ` ${noun}`}
      </span>
      <Button disabled={busy} onClick={older.show}>
        Show older
      </Button>
    </div>
  );
}
