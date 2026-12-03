import { useState } from 'react';
import { reason, sessionOver, type Newsletters, type Sender } from '../api/client';
import { EMPTY } from '../reader/copy';
import { age, useBlockSender, useUnsubscribe } from '../reader/queries';
import { SectionLabel } from '../ui/atoms';
import { Button } from '../ui/Button';
import { Modal } from '../ui/Modal';
import { Cell, Table, TableBody, TableHeader, TableRow, Th } from '../ui/Table';

const COLS = 'grid-cols-[minmax(0,1fr)_70px_70px_200px]';
const META = 'font-mono text-meta text-mute';

/**
 * Under the Connections table: how newsletters arrive, and who they come from. The key and the
 * address are set where Munim is installed, so there is nothing to type here.
 */
export function NewslettersPanel({ state, now }: { state: Newsletters; now: number }) {
  const block = useBlockSender();
  const [leaving, setLeaving] = useState<Sender | undefined>(undefined);

  if (!state.set_up)
    return (
      <section aria-label="Newsletters setup" className="flex max-w-760 flex-col gap-8 px-16 py-14">
        <SectionLabel as="h2">Newsletters</SectionLabel>
        <p className="text-mute">
          Munim can read newsletters sent to an address of yours. The mail is received by Resend and
          collected from there every fifteen minutes. It is set up where Munim is installed: set{' '}
          <code className="font-mono text-meta">MUNIM_RESEND_KEY</code> and{' '}
          <code className="font-mono text-meta">MUNIM_NEWSLETTER_ADDRESS</code>, then start Munim
          again. The README has the steps.
        </p>
      </section>
    );

  return (
    <section aria-label="Newsletters" className="flex max-w-760 flex-col gap-8 px-16 py-14">
      <SectionLabel as="h2">Newsletters</SectionLabel>
      {state.problem && (
        <p role="status" className="text-a3">
          {state.problem}
        </p>
      )}
      <p className="text-mute">
        Subscribe to newsletters with this address. Each email that arrives at it becomes an item
        under Newsletters. A blocked sender&apos;s later mail is not kept.
      </p>
      <p className="font-mono text-sm select-all">{state.address}</p>
      <div role="alert" className="text-note text-a3 empty:hidden">
        {block.isError && !sessionOver(block.error) ? reason(block.error) : null}
      </div>
      <Table label="Newsletter senders">
        <TableHeader className={COLS}>
          <Th>Sender</Th>
          <Th className="text-right">Emails</Th>
          <Th>Last</Th>
          <Th>
            <span className="sr-only">Actions</span>
          </Th>
        </TableHeader>
        <TableBody>
          {state.senders.map((sender) => (
            <TableRow key={sender.id} pad={4} hover={false} className={`${COLS} items-center`}>
              <Cell className="min-w-0">
                <div className={sender.blocked ? 'truncate text-mute' : 'truncate font-medium'}>
                  {sender.name}
                </div>
                <div className={`${META} truncate`}>
                  {sender.address}
                  {sender.unsubscribed_at ? ' · unsubscribed' : sender.blocked ? ' · blocked' : ''}
                </div>
              </Cell>
              <Cell className={`${META} text-right`}>{sender.emails}</Cell>
              <Cell className={META}>{sender.last_at ? age(sender.last_at, now) : ''}</Cell>
              <Cell className="flex justify-end gap-6">
                {sender.can_unsubscribe && (
                  <Button
                    aria-label={`Unsubscribe from ${sender.name}`}
                    onClick={() => {
                      setLeaving(sender);
                    }}
                  >
                    Unsubscribe
                  </Button>
                )}
                <Button
                  aria-label={`${sender.blocked ? 'Unblock' : 'Block'} ${sender.name}`}
                  disabled={block.isPending}
                  onClick={() => {
                    block.mutate({ id: sender.id, blocked: !sender.blocked });
                  }}
                >
                  {sender.blocked ? 'Unblock' : 'Block'}
                </Button>
              </Cell>
            </TableRow>
          ))}
          {state.senders.length === 0 && (
            <div role="row">
              <Cell className="py-12 text-mute">{EMPTY.senders}</Cell>
            </div>
          )}
        </TableBody>
      </Table>
      {leaving && (
        <Unsubscribe
          sender={leaving}
          onClose={() => {
            setLeaving(undefined);
          }}
        />
      )}
    </section>
  );
}

/** Asks first: the request goes to the sender and cannot be taken back from here. */
function Unsubscribe({ sender, onClose }: { sender: Sender; onClose: () => void }) {
  const leave = useUnsubscribe();
  return (
    <Modal label="Unsubscribe" onClose={onClose}>
      <div className="flex w-full max-w-420 flex-col gap-12 rounded-8 border border-line bg-panel p-14">
        <h2 className="text-title font-semibold text-pretty">Unsubscribe from {sender.name}?</h2>
        <p className="text-mute">
          Munim sends this sender its own one-click unsubscribe request, and blocks it. The emails
          that have arrived are kept. To subscribe again, do so at the sender.
        </p>
        <div role="alert" className="text-note text-a3 empty:hidden">
          {leave.isError && !sessionOver(leave.error) ? reason(leave.error) : null}
        </div>
        <div className="flex justify-end gap-6">
          <Button size="md" onClick={onClose}>
            Cancel
          </Button>
          <Button
            size="md"
            danger
            disabled={leave.isPending}
            onClick={() => {
              leave.mutate(sender.id, { onSuccess: onClose });
            }}
          >
            Unsubscribe
          </Button>
        </div>
      </div>
    </Modal>
  );
}
