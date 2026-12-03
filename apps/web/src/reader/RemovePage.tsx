import { useState } from 'react';
import { reason, sessionOver } from '../api/client';
import { Button } from '../ui/Button';
import { Modal } from '../ui/Modal';
import { useRemovePage } from './queries';

/** The Remove button for a page the owner saved or an email, and the dialog that asks first. */
export function RemovePage({
  id,
  title,
  email = false,
}: {
  id: number;
  title: string;
  email?: boolean;
}) {
  const [asking, setAsking] = useState(false);
  const remove = useRemovePage();
  const close = () => {
    setAsking(false);
  };
  return (
    <>
      <Button
        size="md"
        onClick={() => {
          setAsking(true);
        }}
      >
        Remove
      </Button>
      {asking && (
        <Modal label={email ? 'Remove email' : 'Remove page'} onClose={close}>
          <div className="flex w-full max-w-420 flex-col gap-12 rounded-8 border border-line bg-panel p-14">
            <h2 className="text-title font-semibold text-pretty">Remove {title}?</h2>
            <p className="text-mute">
              Its text and the highlights in it are deleted from Munim. Questions you asked about it
              are kept. {email ? 'It cannot be collected again.' : 'The page itself is untouched.'}
            </p>
            <div role="alert" className="text-note text-a3 empty:hidden">
              {remove.isError && !sessionOver(remove.error) ? reason(remove.error) : null}
            </div>
            <div className="flex justify-end gap-6">
              <Button size="md" onClick={close}>
                Cancel
              </Button>
              <Button
                size="md"
                danger
                disabled={remove.isPending}
                onClick={() => {
                  remove.mutate(id, { onSuccess: close });
                }}
              >
                {email ? 'Remove email' : 'Remove page'}
              </Button>
            </div>
          </div>
        </Modal>
      )}
    </>
  );
}
