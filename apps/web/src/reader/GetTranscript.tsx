import { reason, sessionOver } from '../api/client';
import type { ItemDetail } from '../api/client';
import { AiBadge } from '../ui/atoms';
import { Button } from '../ui/Button';
import { TRANSCRIPT } from './copy';
import { useAskForTranscript } from './queries';

/**
 * Under a video that has no transcript: what is known of it, and the button that asks for it
 * (owner's request, 2026-12-06). One that was not fetched says why: a model judged that it is not
 * needed, or a rule left it (designed and approved 2027-01-02).
 */
export function GetTranscript({
  id,
  state,
  why,
}: {
  id: number;
  state: Exclude<ItemDetail['transcript'], 'kept' | null>;
  why: ItemDetail['transcript_why'];
}) {
  const ask = useAskForTranscript();
  const { says, button } = TRANSCRIPT[state];
  return (
    <div className="flex flex-col items-start gap-8 pb-16">
      <div role="status" className="flex items-start gap-8 text-note text-mute empty:hidden">
        {why?.judged && <AiBadge />}
        {why ? (
          <p className="max-w-[60ch] text-pretty">
            <strong className="font-semibold text-ink">{why.head}</strong> {why.text}
          </p>
        ) : (
          says
        )}
      </div>
      {button && (
        <Button
          disabled={ask.isPending}
          onClick={() => {
            ask.mutate(id);
          }}
        >
          {button}
        </Button>
      )}
      <div role="alert" className="text-note text-a3 empty:hidden">
        {ask.isError && !sessionOver(ask.error) ? reason(ask.error) : null}
      </div>
    </div>
  );
}
