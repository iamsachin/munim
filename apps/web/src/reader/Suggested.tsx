import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { useState } from 'react';
import { Link } from 'react-router';
import {
  api,
  reason,
  sessionOver,
  type Feed,
  type FoundSite,
  type Suggestion,
} from '../api/client';
import { say } from '../shell/Undo';
import { SectionLabel } from '../ui/atoms';
import { Button } from '../ui/Button';
import { cx } from '../ui/cx';
import { Field, Wrong } from '../ui/Field';
import { Input } from '../ui/Input';
import { itemPlace } from './links';
import { age } from './queries';

/** A site that could be followed, however it was come by, as the screen draws it. */
export interface Site {
  /** What tells it from the others listed: its site, or a found feed's address. */
  key: string;
  /** What it is called: a feed's title, or a suggested site's address. */
  name: string;
  host: string;
  /** Found by a search of a topic, not suggested from what was saved. */
  found: boolean;
  /** Why it is listed, in a sentence. */
  why: string;
  /** What the add-a-feed call is given: the site's own address, or the feed's. */
  follows: string;
  /** What a found feed says of itself. Often nothing. */
  about: string;
  /** The number beside it in the list: its pages saved, or how many follow it. */
  count: string;
  /** The pages saved from it, which led to its being suggested. */
  led: { title: string; note: string; item: number }[];
}

const many = (n: number, one: string, more = `${one}s`) =>
  `${n.toLocaleString('en-US')} ${n === 1 ? one : more}`;

const saved = (site: Suggestion, now: number): Site => ({
  key: site.host,
  name: site.host,
  host: site.host,
  found: false,
  why: `Suggested because of ${many(site.pages.length, 'page')} saved.`,
  follows: `https://${site.host}`,
  about: '',
  count: String(site.pages.length),
  led: site.pages.map((page) => ({
    title: page.title,
    note: `Saved ${age(page.at, now)} ago`,
    item: page.id,
  })),
});

const COMPACT = new Intl.NumberFormat('en-US', { notation: 'compact' });

const found = (site: FoundSite): Site => ({
  key: site.feed,
  name: site.title,
  host: site.host,
  found: true,
  why: `Found by your search in Feedly’s directory of feeds, where ${many(site.followers, 'reader follows', 'readers follow')} it.`,
  follows: site.feed,
  about: site.about,
  count: site.followers ? COMPACT.format(site.followers) : '',
  led: [],
});

/**
 * Sites worth following (owner's request, designed and approved 2026-12-10): the ones pages
 * were saved from, which the server counts from what it holds, and the feeds about a topic
 * the owner searches, which is one request to Feedly's directory of feeds. Nothing here
 * follows anything: that is the owner's press of Follow feed.
 */
export function useSites() {
  const [now] = useState(() => Date.now());
  const suggested = useQuery({ queryKey: ['suggestions'], queryFn: api.suggestions });
  const search = useMutation({ mutationFn: api.searchSites });
  // The topic whose sites are listed; none while the suggested ones are.
  const [topic, setTopic] = useState('');
  const [key, setKey] = useState<string>();
  // Followed from a search's answer, which is not asked for again: left out here.
  const [gone, setGone] = useState<ReadonlySet<string>>(new Set());
  const list = (
    topic ? (search.data ?? []).map(found) : (suggested.data ?? []).map((site) => saved(site, now))
  ).filter((site) => !gone.has(site.key));
  return {
    topic,
    list,
    chosen: list.find((site) => site.key === key),
    choose: setKey,
    searching: search.isPending,
    problem: search.isError && !sessionOver(search.error) ? reason(search.error) : null,
    search: (typed: string) => {
      search.mutate(typed, {
        onSuccess: (sites) => {
          setTopic(typed);
          setKey(sites[0]?.feed);
        },
      });
    },
    back: () => {
      setTopic('');
      setKey(undefined);
      search.reset();
    },
    followed: (site: Site) => {
      setGone(new Set(gone).add(site.key));
      setKey(undefined);
    },
  };
}

export type Sites = ReturnType<typeof useSites>;

/** Under the owner's feeds: the sites suggested, or the ones a search found. */
export function SiteList({ sites }: { sites: Sites }) {
  if (!sites.topic && sites.list.length === 0) return null;
  return (
    <nav aria-label="Sites to follow" className="flex flex-col gap-2 pt-16">
      <SectionLabel as="h2" className="px-8 pb-4">
        {sites.topic ? `Feeds about “${sites.topic}”` : 'Suggested'}
      </SectionLabel>
      {sites.topic && (
        <button
          type="button"
          onClick={sites.back}
          className="min-h-28 cursor-pointer px-8 text-left text-meta text-accent hover:underline"
        >
          ‹ Back to suggested
        </button>
      )}
      {sites.list.length === 0 && (
        <p className="px-8 text-meta text-mute">No feed was found for this topic.</p>
      )}
      {sites.list.map((site) => (
        <button
          key={site.key}
          type="button"
          aria-current={site.key === sites.chosen?.key || undefined}
          onClick={() => {
            sites.choose(site.key);
          }}
          className={cx(
            'flex cursor-pointer justify-between gap-8 rounded-5 px-8 py-dn-3 text-left hover:bg-card',
            site.key === sites.chosen?.key ? 'bg-card text-ink' : 'text-mute',
          )}
        >
          <span className="truncate">{site.name}</span>
          <span className="text-meta text-mute">{site.count}</span>
        </button>
      ))}
    </nav>
  );
}

/**
 * The field that finds feeds by a topic. Its words say what the owner gets, feeds to follow,
 * and only then where from: as "Search by topic" with a hint about where it asked and no
 * button, it read as a search of that place (owner's question, 2026-12-10).
 */
export function TopicSearch({ sites }: { sites: Sites }) {
  const [typed, setTyped] = useState('');
  const [missing, setMissing] = useState(false);
  return (
    <form
      className="flex flex-col gap-8 px-2 pt-8"
      onSubmit={(e) => {
        e.preventDefault();
        const topic = typed.trim().replace(/\s+/g, ' ');
        setMissing(!topic);
        if (topic && !sites.searching) sites.search(topic);
      }}
    >
      <Field
        label="Find feeds by topic"
        hint="Lists feeds about it to follow, from Feedly’s directory of feeds."
        error={missing ? 'Type a topic to find feeds for' : sites.problem}
      >
        <Input
          size="md"
          aria-label="Find feeds by topic"
          placeholder="A topic, like travel"
          value={typed}
          onChange={(e) => {
            setTyped(e.target.value);
            setMissing(false);
          }}
        />
      </Field>
      <Button type="submit" size="md" disabled={sites.searching}>
        {sites.searching ? 'Finding…' : 'Find feeds'}
      </Button>
    </form>
  );
}

/** One site, in the room the articles and the article have: why it is listed, and what to do. */
export function SitePane({
  site,
  sites,
  onFollowed,
  className,
}: {
  site: Site;
  sites: Sites;
  onFollowed: (feed: Feed) => void;
  className?: string;
}) {
  const queries = useQueryClient();
  const refresh = (...keys: string[]) =>
    Promise.all(keys.map((key) => queries.invalidateQueries({ queryKey: [key] })));
  // A suggested site's own address, of which the server adds the feed its page names; or the
  // address of the feed that was found.
  const follow = useMutation({
    mutationFn: () => api.addFeed(site.follows),
    onSuccess: (feed) => {
      say(`Following ${feed.title}.`);
      sites.followed(site);
      onFollowed(feed);
      return refresh('feeds', 'items', 'counts', 'suggestions');
    },
  });
  const pass = useMutation({
    mutationFn: (passed: boolean) => api.passSite({ host: site.host, passed }),
    onSuccess: (list, passed) => {
      queries.setQueryData(['suggestions'], list);
      if (passed)
        say(`${site.host} will not be suggested again.`, () => {
          pass.mutate(false);
        });
    },
  });
  return (
    <section
      aria-label="Site to follow"
      className={cx('flex min-h-0 flex-col gap-16 overflow-y-auto bg-panel px-24 py-24', className)}
    >
      <div className="flex flex-col gap-4">
        <h2 className="text-title font-semibold">{site.name}</h2>
        {site.name !== site.host && <span className="text-meta text-mute">{site.host}</span>}
        <p className="max-w-[60ch] text-mute">
          {site.why} Munim has not asked this site for anything yet.
        </p>
        {/* A found feed's own words about itself, as the directory has them. */}
        {site.about && <p className="max-w-[60ch]">{site.about}</p>}
      </div>
      <div className="flex flex-col gap-8">
        <div className="flex items-center gap-8">
          <Button
            variant="primary"
            compact
            disabled={follow.isPending}
            onClick={() => {
              follow.mutate();
            }}
          >
            {follow.isPending ? 'Following…' : 'Follow feed'}
          </Button>
          {!site.found && (
            <Button
              disabled={pass.isPending}
              onClick={() => {
                pass.mutate(true);
              }}
            >
              Not interested
            </Button>
          )}
        </div>
        <Wrong>{follow.isError && !sessionOver(follow.error) ? reason(follow.error) : null}</Wrong>
      </div>
      {site.led.length > 0 && (
        <div className="flex max-w-620 flex-col">
          <SectionLabel as="h3" className="border-b border-line pb-8">
            What led here
          </SectionLabel>
          {site.led.map((line) => (
            <div key={line.item} className="flex flex-col gap-2 border-b border-rule py-8">
              <Link to={itemPlace(line.item)} className="text-ink hover:underline">
                {line.title}
              </Link>
              <span className="text-meta text-mute">{line.note}</span>
            </div>
          ))}
        </div>
      )}
    </section>
  );
}
