import { useMutation, useQueryClient } from '@tanstack/react-query';
import { useEffect, useRef, useState } from 'react';
import { createPortal } from 'react-dom';
import { api, reason, sessionOver } from '../api/client';
import { StatusDot } from '../ui/atoms';
import { LinkPreview } from './LinkPreview';

const ITEM =
  'cursor-pointer rounded-5 px-8 py-dn-3 text-left text-mute outline-none hover:bg-card hover:text-ink focus-visible:bg-card focus-visible:text-ink';

/**
 * Every link that leaves Munim asks what to do with it when it is pressed (owner's request,
 * 2026-12-04): wherever it is in the app, in an item's text or beside it. It is one listener
 * for the whole page, so a link added later needs nothing to have its menu. Preview (owner's
 * request, 2026-12-07) shows the page's article over the screen first. A link to another
 * screen of Munim, a download, a click with a modifier key, and an open item's own "Open
 * original" (`data-direct`; owner's decision, 2026-12-04) are left to the browser.
 */
export function LinkMenus() {
  const [pressed, setPressed] = useState<HTMLAnchorElement | null>(null);
  const [previewed, setPreviewed] = useState<string | null>(null);
  useEffect(() => {
    const press = (event: MouseEvent) => {
      if (event.defaultPrevented || event.metaKey || event.ctrlKey || event.shiftKey) return;
      if (event.altKey || !(event.target instanceof Element)) return;
      const link = event.target.closest<HTMLAnchorElement>('a[href]');
      if (!link || link.origin === window.location.origin || link.hasAttribute('download')) return;
      // An item's own "Open original" opens at once: Save and Read later are beside it.
      if (link.hasAttribute('data-direct')) return;
      if (link.protocol !== 'https:' && link.protocol !== 'http:') return;
      event.preventDefault();
      setPressed(link);
    };
    document.addEventListener('click', press);
    return () => {
      document.removeEventListener('click', press);
    };
  }, []);
  return (
    <>
      {pressed && (
        <LinkMenu
          // A menu of its own for each link pressed, so one link's answer is not shown for another.
          key={pressed.href}
          link={pressed}
          onPreview={() => {
            // The link has the cursor again when the preview is put away.
            pressed.focus();
            setPreviewed(pressed.href);
            setPressed(null);
          }}
          onClose={() => {
            setPressed(null);
          }}
        />
      )}
      {previewed && (
        <LinkPreview
          key={previewed}
          href={previewed}
          onClose={() => {
            setPreviewed(null);
          }}
        />
      )}
    </>
  );
}

/**
 * What can be done with a link, shown under it: open it, or have Munim fetch its page and keep
 * it, among the saved or for later. The owner stays where they are, and the menu says what
 * came of it.
 */
function LinkMenu({
  link,
  onPreview,
  onClose,
}: {
  link: HTMLAnchorElement;
  onPreview: () => void;
  onClose: () => void;
}) {
  const box = useRef<HTMLDivElement>(null);
  const queries = useQueryClient();
  const keep = useMutation({
    mutationFn: (to: 'later' | 'saved') => api.savePage(link.href, to),
    onSuccess: () =>
      Promise.all(['items', 'counts'].map((key) => queries.invalidateQueries({ queryKey: [key] }))),
  });

  useEffect(() => {
    box.current?.querySelector('button')?.focus();
    // Anything done elsewhere puts the menu away: it belongs to where the link was.
    const away = (event: Event) => {
      if (!box.current?.contains(event.target as Node)) onClose();
    };
    const key = (event: KeyboardEvent) => {
      // While it is open the keys are its own: none is a shortcut of the screen behind it
      // (Escape there closes the open item).
      event.stopPropagation();
      if (event.key === 'Escape' || event.key === 'Tab') {
        event.preventDefault();
        link.focus();
        onClose();
      }
      const step = { ArrowDown: 1, ArrowUp: -1 }[event.key];
      if (!step) return;
      event.preventDefault();
      const items = [...(box.current?.querySelectorAll('button') ?? [])];
      const at = items.indexOf(document.activeElement as HTMLButtonElement);
      items[(at + step + items.length) % items.length]?.focus();
    };
    window.addEventListener('pointerdown', away);
    window.addEventListener('scroll', away, true);
    window.addEventListener('resize', away);
    window.addEventListener('keydown', key, true);
    return () => {
      window.removeEventListener('pointerdown', away);
      window.removeEventListener('scroll', away, true);
      window.removeEventListener('resize', away);
      window.removeEventListener('keydown', key, true);
    };
  }, [link, onClose]);

  // Under the link, or above it where there is no room below. It follows the link, so its
  // place is computed, not a design value.
  const at = link.getBoundingClientRect();
  const above = at.bottom + 160 > window.innerHeight;
  const place = {
    left: Math.max(8, Math.min(at.left, window.innerWidth - 228)),
    top: above ? at.top - 4 : at.bottom + 4,
  };
  const failed = keep.isError && !sessionOver(keep.error);
  const choice = (name: string, chosen: () => void) => (
    <button type="button" role="menuitem" className={ITEM} onClick={chosen}>
      {name}
    </button>
  );

  // Drawn in the part of the page the link is in, so it belongs to the same landmark; in the
  // dialog for a link in one (a preview), since nothing outside an open dialog can be pressed.
  return createPortal(
    <div
      ref={box}
      style={place}
      className={`fixed z-10 w-220 rounded-8 border border-line bg-panel p-8 text-body ${above ? '-translate-y-full' : ''}`}
    >
      {keep.isIdle ? (
        <div role="menu" aria-label="Link" tabIndex={-1} className="flex flex-col outline-none">
          {choice('Open', () => {
            window.open(link.href, '_blank', 'noopener,noreferrer');
            onClose();
          })}
          {choice('Preview', onPreview)}
          {choice('Save', () => {
            keep.mutate('saved');
          })}
          {choice('Read later', () => {
            keep.mutate('later');
          })}
        </div>
      ) : (
        // The page is fetched before the server answers, which can take a few seconds.
        <div
          role={failed ? 'alert' : 'status'}
          aria-label="Link"
          className="flex gap-8 px-8 py-dn-3 text-note"
        >
          {!keep.isPending && (
            <span className="pt-4">
              <StatusDot tone={failed ? 'a3' : 'ok'} />
            </span>
          )}
          <span className={keep.isPending ? 'text-mute' : failed ? 'text-pretty' : ''}>
            {keep.isPending && 'Fetching the page…'}
            {keep.isSuccess && (keep.variables === 'saved' ? 'Saved' : 'Added to Read later')}
            {failed && reason(keep.error)}
          </span>
        </div>
      )}
    </div>,
    link.closest('dialog, main, nav, aside, header') ?? document.body,
  );
}
