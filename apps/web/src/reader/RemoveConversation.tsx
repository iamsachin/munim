import { useState } from 'react';
import { reason, sessionOver } from '../api/client';
import { Button } from '../ui/Button';
import { Modal } from '../ui/Modal';
import { CONVERSATION_REMOVAL } from './copy';
import { useRemoveConversation } from './queries';

/**
 * The Remove button of the open conversation, and the dialog that asks first (owner's request,
 * 2026-12-05). `id` is any of its questions: the whole conversation goes.
 */
export function RemoveConversation({ id }: { id: number }) {
  const [asking, setAsking] = useState(false);
  const remove = useRemoveConversation();
  const close = () => {
    setAsking(false);
  };
  return (
    <>
      <Button
        className="font-sans"
        onClick={() => {
          setAsking(true);
        }}
      >
        Remove
      </Button>
      {asking && (
        <Modal label="Remove conversation" onClose={close}>
          <div className="flex w-full max-w-420 flex-col gap-12 rounded-8 border border-line bg-panel p-14 font-sans text-body text-ink">
            <h2 className="text-title font-semibold text-pretty">Remove this conversation?</h2>
            <p className="text-mute">{CONVERSATION_REMOVAL}</p>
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
                Remove conversation
              </Button>
            </div>
          </div>
        </Modal>
      )}
    </>
  );
}
