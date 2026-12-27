import type { SyntheticEvent } from 'react';
import { reason, sessionOver } from '../api/client';
import { useBookMail, useSetBookMail } from '../reader/bookQueries';
import { say } from '../shell/Undo';
import { SectionLabel } from '../ui/atoms';
import { Button } from '../ui/Button';
import { Card } from '../ui/Card';
import { Field, Wrong } from '../ui/Field';
import { Input } from '../ui/Input';
import { ErrorState, LoadingRows } from '../ui/States';

/** Where books are mailed to, and who may send them (owner's request, 2026-12-27). */
export function BookMailCard() {
  const mail = useBookMail();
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
    <Card aria-label="Books by mail" className="gap-8">
      <SectionLabel as="h2">Books by mail</SectionLabel>
      {mail.isPending && <LoadingRows what="the addresses" rows={2} />}
      {mail.isError && !sessionOver(mail.error) && (
        <ErrorState what="the addresses" onRetry={() => void mail.refetch()} />
      )}
      {mail.data && !mail.data.can && (
        <p className="text-mute">
          Mail a book to Munim and it is put on your shelf. This needs a Resend key, which is set
          where Munim is installed: see “Books by mail” in the README.
        </p>
      )}
      {mail.data?.can && (
        <form onSubmit={save} className="flex flex-col gap-16">
          <Field
            label="Address for books"
            hint={
              mail.data.domain
                ? `Any name you like at ${mail.data.domain}, but not the one for newsletters.`
                : 'At the domain Resend receives your mail for.'
            }
          >
            <Input
              name="address"
              type="text"
              inputMode="email"
              autoComplete="off"
              spellCheck={false}
              placeholder={mail.data.domain && `book@${mail.data.domain}`}
              defaultValue={mail.data.address}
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
              defaultValue={mail.data.senders.join(', ')}
            />
          </Field>
          <Wrong>
            {set.isError
              ? reason(set.error)
              : mail.data.problem && `The last book mailed: ${mail.data.problem}`}
          </Wrong>
          <div className="flex items-center gap-16">
            <Button type="submit" size="md" disabled={set.isPending}>
              Save addresses
            </Button>
            <span className="text-mute">Leave both empty to switch it off.</span>
          </div>
        </form>
      )}
    </Card>
  );
}
