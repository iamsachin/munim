import type { SyntheticEvent } from 'react';
import { reason, type BookMail } from '../api/client';
import { useSetBookMail } from '../reader/bookQueries';
import { say } from '../shell/Undo';
import { SectionLabel } from '../ui/atoms';
import { Button } from '../ui/Button';
import { Field, Wrong } from '../ui/Field';
import { Input } from '../ui/Input';

/** Under the Connections table: where books are mailed to, and who may send them. */
export function BookMailPanel({ state }: { state: BookMail }) {
  const set = useSetBookMail();
  const save = (event: SyntheticEvent<HTMLFormElement>) => {
    event.preventDefault();
    const form = new FormData(event.currentTarget);
    const read = (name: string) => {
      const typed = form.get(name);
      return typeof typed === 'string' ? typed : '';
    };
    set.mutate(
      {
        address: read('address').trim(),
        senders: read('senders')
          .split(/[\s,;]+/)
          .filter(Boolean),
      },
      {
        onSuccess: ({ address }) => {
          say(address ? `Books can now be mailed to ${address}` : 'Books by mail is off');
        },
      },
    );
  };
  return (
    <section aria-label="Books by mail" className="flex max-w-760 flex-col gap-8 px-16 py-16">
      <SectionLabel as="h2">Books by mail</SectionLabel>
      {!state.can && (
        <p className="text-mute">
          Mail a book to Munim and it is put on your shelf. This needs a Resend key, which is set
          where Munim is installed: see “Books by mail” in the README.
        </p>
      )}
      {state.can && (
        <form onSubmit={save} className="flex flex-col gap-16">
          <Field
            label="Address for books"
            hint={
              state.domain
                ? `Any name you like at ${state.domain}, but not the one for newsletters.`
                : 'At the domain Resend receives your mail for.'
            }
          >
            <Input
              name="address"
              type="text"
              inputMode="email"
              autoComplete="off"
              spellCheck={false}
              placeholder={state.domain && `book@${state.domain}`}
              defaultValue={state.address}
            />
          </Field>
          <Field
            label="Addresses you send from"
            hint="With commas between them. Mail from any other address is ignored."
          >
            <Input
              name="senders"
              type="text"
              inputMode="email"
              autoComplete="off"
              spellCheck={false}
              defaultValue={state.senders.join(', ')}
            />
          </Field>
          <Wrong>
            {set.isError
              ? reason(set.error)
              : state.problem && `The last book mailed: ${state.problem}`}
          </Wrong>
          <div className="flex items-center gap-16">
            <Button type="submit" size="md" disabled={set.isPending}>
              Save addresses
            </Button>
            <span className="text-mute">Leave both empty to switch it off.</span>
          </div>
        </form>
      )}
    </section>
  );
}
