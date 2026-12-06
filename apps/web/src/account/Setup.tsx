import { useState } from 'react';
import { api, reason } from '../api/client';
import { Button } from '../ui/Button';
import { Field } from '../ui/Field';
import { focusOnMount, Input } from '../ui/Input';
import { AuthCard } from './AuthCard';
import { MIN_PASSPHRASE, passphraseProblem } from './auth';
import { useSession } from './session';

/** First run: choose the passphrase, then straight into the app. */
export function Setup() {
  const session = useSession();
  const [passphrase, setPassphrase] = useState('');
  const [repeat, setRepeat] = useState('');
  const [problem, setProblem] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);

  const create = async () => {
    const found = passphraseProblem(passphrase, repeat);
    setProblem(found);
    if (found || busy) return;
    setBusy(true);
    try {
      await api.setup(passphrase);
      session.set('open');
    } catch (error) {
      setProblem(reason(error));
    } finally {
      setBusy(false);
    }
  };

  return (
    <AuthCard heading="Set a passphrase" documentTitle="Set up">
      <p className="text-mute">
        It is the only way into this Munim. There is one owner and no username.
      </p>
      <form
        className="flex flex-col gap-16"
        onSubmit={(e) => {
          e.preventDefault();
          void create();
        }}
      >
        <Field
          label="Passphrase"
          hint={
            <span id="setup-rule">
              At least {MIN_PASSPHRASE} characters. A few unrelated words work well
            </span>
          }
          error={problem}
          errorId="setup-problem"
        >
          <Input
            ref={focusOnMount}
            size="lg"
            type="password"
            autoComplete="new-password"
            aria-label="Passphrase"
            aria-describedby="setup-rule setup-problem"
            aria-invalid={problem !== null}
            value={passphrase}
            onChange={(e) => {
              setPassphrase(e.target.value);
            }}
          />
        </Field>
        <Field label="Repeat passphrase">
          <Input
            size="lg"
            type="password"
            autoComplete="new-password"
            aria-label="Repeat passphrase"
            value={repeat}
            onChange={(e) => {
              setRepeat(e.target.value);
            }}
          />
        </Field>
        <Button type="submit" variant="primary" className="self-start" disabled={busy}>
          Create and open Munim
        </Button>
      </form>
    </AuthCard>
  );
}
