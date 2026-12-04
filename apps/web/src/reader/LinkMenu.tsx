import { useMutation, useQueryClient } from '@tanstack/react-query';
import { useEffect, useRef, useState, type KeyboardEvent } from 'react';
import { createPortal } from 'react-dom';
import { api, reason, sessionOver } from '../api/client';
import { StatusDot } from '../ui/atoms';

const ITEM =
  'cursor-pointer rounded-5 px-8 py-dn-3 text-left text-mute outline-none hover:bg-card hover:text-ink focus-visible:bg-card focus-visible:text-ink';

/**
 * Every link that leaves Munim asks what to do with it when it is pressed (owner's request,
 * 2026-12-04): wherever it is in the app, in an item's text or beside it. It is one listener
 * for the whole page, so a link added later needs nothing to have its menu. A link to another
 * screen of Munim, a download and a click with a modifier key are left to the browser.
 */
export function LinkMenus() {
  const [pressed, setPressed] = useState<HTMLAnchorElement | null>(null);
  useEffect(() => {
    const press = (event: MouseEvent) => {
      if (event.defaultPrevented || event.metaKey || event.ctrlKey || event.shiftKey) return;
      if (event.altKey || !(event.target instanceof Element)) return;
      const link = event.target.closest<HTMLAnchorElement>('a[href]');
      if (!link || link.origin === window.location.origin || link.hasAttribute('download')) return;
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
    pressed && (
      <LinkMenu
        // A menu of its own for each link pressed, so one link's answer is not shown for another.
        key={pressed.href}
        link={pressed}
        onClose={() => {
          setPressed(null);
        }}
      />
    )
  );
}

/**
 * What can be done with a link, shown under it: open it, or have Munim fetch its page and keep
 * it, among the saved or for later. The owner stays where they are, and the menu says what
 * came of it.
 */
function LinkMenu({ link, onClose }: { link: HTMLAnchorElement; onClose: () => void }) {
  const menu = useRef<HTMLDivElement>(null);
  const queries = useQueryClient();
  const keep = useMutation({
    mutationFn: (to: 'later' | 'saved') => api.savePage(link.href, to),
    onSuccess: () =>
      Promise.all(['items', 'counts'].map((key) => queries.invalidateQueries({ queryKey: [key] }))),
  });
  const close = (toLink = false) => {
    if (toLink) link.focus();
    onClose();
  };

  useEffect(() => {
    menu.current?.querySelector('button')?.focus();
    // Anything done elsewhere puts the menu away: it belongs to where the link was.
    const away = (event: Event) => {
      if (!menu.current?.contains(event.target as Node)) onClose();
    };
    window.addEventListener('pointerdown', away);
    window.addEventListener('scroll', away, true);
    window.addEventListener('resize', away);
    return () => {
      window.removeEventListener('pointerdown', away);
      window.removeEventListener('scroll', away, true);
      window.removeEventListener('resize', away);
    };
  }, [onClose]);

  const keys = (event: KeyboardEvent) => {
    if (event.key === 'Escape' || event.key === 'Tab') {
      if (event.key === 'Escape') event.preventDefault();
      // Not a key for the screen behind (Escape there closes the open item).
      event.stopPropagation();
      close(true);
    }
    const step = { ArrowDown: 1, ArrowUp: -1 }[event.key];
    if (!step) return;
    event.preventDefault();
    const items = [...(menu.current?.querySelectorAll('button') ?? [])];
    const at = items.indexOf(document.activeElement as HTMLButtonElement);
    items[(at + step + items.length) % items.length]?.focus();
  };

  // Under the link, or above it where there is no room below. It follows the link, so its
  // place is computed, not a design value.
  const box = link.getBoundingClientRect();
  const above = box.bottom + 130 > window.innerHeight;
  const place = {
    left: Math.max(8, Math.min(box.left, window.innerWidth - 228)),
    top: above ? box.top - 4 : box.bottom + 4,
  };
  const failed = keep.isError && !sessionOver(keep.error);

  // Drawn in the part of the page the link is in, so it belongs to the same landmark.
  return createPortal(
    <div
      ref={menu}
      role="menu"
      tabIndex={-1}
      aria-label="Link"
      onKeyDown={keys}
      style={place}
      className={`fixed z-10 flex w-220 flex-col rounded-8 border border-line bg-panel p-6 text-body ${above ? '-translate-y-full' : ''}`}
    >
      {keep.isIdle ? (
        <>
          <button
            type="button"
            role="menuitem"
            className={ITEM}
            onClick={() => {
              window.open(link.href, '_blank', 'noopener,noreferrer');
              close();
            }}
          >
            Open
          </button>
          <button
            type="button"
            role="menuitem"
            className={ITEM}
            onClick={() => {
              keep.mutate('saved');
            }}
          >
            Save
          </button>
          <button
            type="button"
            role="menuitem"
            className={ITEM}
            onClick={() => {
              keep.mutate('later');
            }}
          >
            Read later
          </button>
        </>
      ) : (
        // The page is fetched before the server answers, which can take a few seconds.
        <div role={failed ? 'alert' : 'status'} className="flex gap-8 px-8 py-dn-3 text-note">
          {!keep.isPending && (
            <span className="pt-5">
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
    link.closest('main, nav, aside, header') ?? document.body,
  );
}
