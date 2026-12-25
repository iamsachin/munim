import { useMutation, useQueryClient } from '@tanstack/react-query';
import { useState } from 'react';
import { api, reason, sessionOver, type Item, type MuteIn } from '../api/client';
import { say } from '../shell/Undo';
import { SectionLabel } from '../ui/atoms';
import { Button } from '../ui/Button';
import { Field, Wrong } from '../ui/Field';
import { Input } from '../ui/Input';

/**
 * Hides something, brings it back, or shows one item in spite of it (owner's request, mocked
 * and approved 2026-12-25). Each is done at once, with Undo. A mute reaches every list there
 * is, so everything held is asked for again. What is said, and `muted`, are the mutations' own
 * and not each call's: the card they were pressed on goes with its item.
 */
export function useMuting(muted?: () => void) {
  const queries = useQueryClient();
  const again = () => queries.invalidateQueries();
  const add = useMutation({
    mutationFn: api.addMute,
    onSuccess: ({ id, name }) => {
      say(`Muted ${name}.`, () => {
        remove.mutate({ id });
      });
      muted?.();
      return again();
    },
  });
  const remove = useMutation({
    /** `was` is what it muted, when the owner unmuted it and may want it back. */
    mutationFn: ({ id }: { id: number; was?: MuteIn }) => api.removeMute(id),
    onSuccess: (_, { was }) => {
      if (was) {
        say(`Unmuted ${was.name}.`, () => {
          add.mutate(was);
        });
      }
      return again();
    },
  });
  const change = useMutation({
    mutationFn: ({ id, unmuted }: { id: number; unmuted: boolean }) =>
      api.changeItem(id, { unmuted }),
    onSuccess: (_, { id, unmuted }) => {
      if (unmuted) {
        say('It is back in your lists.', () => {
          change.mutate({ id, unmuted: false });
        });
      }
      return again();
    },
  });
  const failed = [add, remove, change].find((one) => one.isError && !sessionOver(one.error));
  return {
    problem: failed ? reason(failed.error) : null,
    forget: () => {
      add.reset();
    },
    mute: (what: MuteIn) => {
      add.mutate(what);
    },
    unmute: ({ id, kind, name }: MuteIn & { id: number }) => {
      remove.mutate({ id, was: { kind, name } });
    },
    showItem: (id: number) => {
      change.mutate({ id, unmuted: true });
    },
  };
}

interface Shown {
  item: Pick<Item, 'source' | 'by' | 'site'>;
  show: (shown: boolean) => void;
}

/** Opens the card below. A page the owner saved is never hidden, so it has no such button. */
export function MuteButton({ item, shown, show }: Shown & { shown: boolean }) {
  if (item.source === 'WEB') return null;
  return (
    <Button
      aria-pressed={shown}
      onClick={() => {
        show(!shown);
      }}
    >
      Mute
    </Button>
  );
}

/** What can be muted from an open item: who posted it, its site, or words of its title. */
export function MuteCard({ item, show }: Shown) {
  const { problem, forget, mute } = useMuting(() => {
    show(false);
  });
  const [word, setWord] = useState('');
  const [missing, setMissing] = useState(false);
  if (item.source === 'WEB') return null;
  return (
    <section
      aria-label="Mute"
      className="flex flex-none flex-col items-start gap-8 rounded-8 border border-line bg-card p-16"
    >
      <SectionLabel as="h3">Mute</SectionLabel>
      <Wrong>{problem}</Wrong>
      {item.by && (
        <Button
          onClick={() => {
            mute({ kind: 'person', name: item.by });
          }}
        >
          Posts by {item.by}
        </Button>
      )}
      {item.site && (
        <Button
          onClick={() => {
            mute({ kind: 'site', name: item.site });
          }}
        >
          Everything from {item.site}
        </Button>
      )}
      <form
        className="flex w-full max-w-300 items-end gap-8"
        onSubmit={(e) => {
          e.preventDefault();
          setMissing(!word.trim());
          if (word.trim()) mute({ kind: 'word', name: word });
        }}
      >
        <Field
          label="Titles with"
          error={missing ? 'Type a word or phrase to mute.' : null}
          className="flex-1"
        >
          <Input
            size="md"
            value={word}
            onChange={(e) => {
              setWord(e.target.value);
              setMissing(false);
              forget();
            }}
          />
        </Field>
        <Button type="submit" size="md">
          Mute words
        </Button>
      </form>
      <p className="text-meta text-mute">What you mute is listed under Settings, Muted.</p>
    </section>
  );
}
