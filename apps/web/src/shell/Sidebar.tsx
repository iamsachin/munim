import { useCounts, useFeeds, useTags } from '../reader/queries';
import { tagPlace, tagTone } from '../reader/Tags';
import { SOURCES, type Source } from '../ui/atoms';
import { NavRow } from '../ui/NavRow';
import { Brand } from './Brand';
import { MOD } from './shortcuts';
import { useState, type ReactNode } from 'react';
import { useLocation } from 'react-router';

const SOURCE_ROWS: Source[] = ['X', 'HN', 'YT', 'WEB', 'NL'];

function Group({ label, children }: { label: string; children: ReactNode }) {
  return (
    <nav aria-label={label} className="flex flex-col">
      <span aria-hidden="true" className="px-8 pb-4 text-meta font-semibold text-mute">
        {label}
      </span>
      {children}
    </nav>
  );
}

const SETTINGS = ['/connections', '/ai', '/activity', '/muted', '/notifications', '/settings'];

/**
 * A group that is shut until asked for (owner's request, 2026-12-06: twenty-one rows made
 * every choice slower). It is open while the screen in front is one of its own, and otherwise
 * as the owner last left it in this browser.
 */
function Fold({
  name,
  label,
  inside,
  trouble,
  children,
}: {
  name: string;
  label: string;
  /** What is wrong with something inside, said whether it is open or shut. */
  trouble?: string;
  inside: readonly string[];
  children: ReactNode;
}) {
  const key = `munim.sidebar.${name}`;
  const here = useLocation().pathname;
  const [asked, setAsked] = useState(() => {
    try {
      return localStorage.getItem(key) === 'open';
    } catch {
      return false;
    }
  });
  const open = asked || inside.some((path) => here.startsWith(path));
  return (
    <details open={open} className="group">
      <summary
        onClick={(e) => {
          // Kept in step by hand, so that it cannot be shut on the screen being shown.
          e.preventDefault();
          setAsked(!open);
          try {
            localStorage.setItem(key, open ? 'shut' : 'open');
          } catch {
            // Not kept: it opens shut next time.
          }
        }}
        className="flex cursor-pointer list-none items-center justify-between gap-8 rounded-5 px-8 py-dn-3 text-mute hover:bg-card [&::-webkit-details-marker]:hidden"
      >
        <span className="flex items-center gap-8">
          <span className="size-6" />
          <span className="flex flex-col">
            {label}
            {trouble && <span className="text-code text-a3">{trouble}</span>}
          </span>
        </span>
        <span aria-hidden="true" className="text-code group-open:rotate-90">
          ›
        </span>
      </summary>
      <nav aria-label={label} className="flex flex-col pb-8">
        {children}
      </nav>
    </details>
  );
}

export function Sidebar({ onCommands }: { onCommands: () => void }) {
  const feeds = useFeeds();
  const tags = useTags();
  // Undefined until the server answers: a row then shows no number rather than a wrong one.
  const counts = useCounts().data;
  return (
    <aside className="flex min-h-0 flex-col border-r border-line bg-panel">
      {/* The navigation scrolls on short windows; the commands button below stays in view. */}
      <div className="flex min-h-0 flex-1 flex-col gap-16 overflow-y-auto px-8 pt-16 pb-8">
        <div className="px-8">
          <Brand />
        </div>
        <Group label="Read">
          <NavRow name="Today" to="/today" />
          <NavRow name="Stream" count={counts?.stream} to="/stream" />
          <NavRow name="Continue reading" count={counts?.begun} to="/continue" />
          <NavRow name="Read later" count={counts?.later} to="/later" />
          <NavRow name="Saved" count={counts?.saved} to="/saved" />
          {/* In plain sight once an email has arrived: under Sources, which is shut until
              asked for, the owner could not find them (2026-12-09). */}
          {(counts?.sources.NL ?? 0) > 0 && (
            <NavRow name="Newsletters" count={counts?.sources.NL} to="/stream/nl" />
          )}
          <NavRow name="Books" count={counts?.books} to="/books" />
          <NavRow
            name="Highlights"
            count={counts && counts.highlights + counts.book_highlights}
            to="/highlights"
          />
        </Group>
        <Group label="Made for you">
          <NavRow name="Discover" to="/discover" within />
          <NavRow name="Digest" to="/digest" />
          <NavRow name="Watches" count={counts?.watches} to="/watches" />
          <NavRow name="Ask" dot="accent" to="/ask" />
        </Group>
        <div className="flex flex-col border-t border-line pt-8">
          <Fold name="sources" label="Sources" inside={['/stream/', '/rss']}>
            {SOURCE_ROWS.map((s) => (
              <NavRow
                key={s}
                name={SOURCES[s].name}
                count={counts?.sources[s]}
                dot={SOURCES[s].tone}
                to={`/stream/${s.toLowerCase()}`}
              />
            ))}
            <NavRow
              name="RSS feeds"
              count={feeds.data?.reduce((n, f) => n + f.articles, 0)}
              to="/rss"
            />
          </Fold>
          {/* Each tag is a view of what is under it. There is no row until there is a tag. */}
          {tags.data && tags.data.length > 0 && (
            <Fold name="tags" label="Tags" inside={['/tags/']}>
              {tags.data.map((tag) => (
                <NavRow
                  key={tag.name}
                  name={tag.name}
                  count={tag.items + tag.highlights}
                  dot={tagTone(tag.name)}
                  to={tagPlace(tag.name)}
                />
              ))}
            </Fold>
          )}
          <Fold
            name="settings"
            label="Settings"
            inside={SETTINGS}
            trouble={
              counts?.problems
                ? `${String(counts.problems)} ${counts.problems === 1 ? 'source has' : 'sources have'} a problem`
                : undefined
            }
          >
            <NavRow name="Connections" to="/connections" />
            <NavRow name="AI" to="/ai" />
            <NavRow name="Activity" to="/activity" />
            <NavRow name="Muted" to="/muted" />
            <NavRow name="Notifications" to="/notifications" />
            <NavRow name="Security and settings" to="/settings" />
          </Fold>
        </div>
      </div>
      {/* The handoff has an encryption status button here; this slot now opens the commands. */}
      <button
        type="button"
        onClick={onCommands}
        className="mx-8 mt-8 mb-16 flex flex-none cursor-pointer items-center justify-between gap-8 rounded-5 border border-line px-8 py-8 text-left text-code text-mute hover:border-accent"
      >
        Commands
        <span>
          {MOD}
          {MOD === 'Ctrl' ? ' ' : ''}K
        </span>
      </button>
    </aside>
  );
}
