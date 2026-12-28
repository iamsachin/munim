import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { useState } from 'react';
import { Link } from 'react-router';
import { api, reason, sessionOver, type FoundSite, type Suggestion } from '../api/client';
import { say } from '../shell/Undo';
import { Button } from '../ui/Button';
import { Field, Wrong } from '../ui/Field';
import { Input } from '../ui/Input';
import { itemPlace } from './links';
import { age } from './queries';

/** A site that could be followed, however it was come by, as the screen draws it. */
interface Site {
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
  led: site.pages.map((page) => ({
    title: page.title,
    note: `Saved ${age(page.at, now)} ago`,
    item: page.id,
  })),
});

const found = (site: FoundSite): Site => ({
  key: site.feed,
  name: site.title,
  host: site.host,
  found: true,
  why: `${many(site.followers, 'reader follows', 'readers follow')} it on Feedly`,
  follows: site.feed,
  about: site.about,
  led: [],
});

/**
 * Sites worth following (owner's request, designed and approved 2026-12-10): the ones pages
 * were saved from, which the server counts from what it holds, and the feeds about a topic
 * the owner searches, which is one request to Feedly's directory of feeds. Nothing here
 * follows anything: that is the owner's press of Follow feed.
 */
function useSites() {
  const [now] = useState(() => Date.now());
  const suggested = useQuery({ queryKey: ['suggestions'], queryFn: api.suggestions });
  const search = useMutation({ mutationFn: api.searchSites });
  // The topic whose sites are listed; none while the suggested ones are.
  const [topic, setTopic] = useState('');
  // Followed from a search's answer, which is not asked for again: left out here.
  const [gone, setGone] = useState<ReadonlySet<string>>(new Set());
  const list = (
    topic ? (search.data ?? []).map(found) : (suggested.data ?? []).map((site) => saved(site, now))
  ).filter((site) => !gone.has(site.key));
  return {
    topic,
    list,
    searching: search.isPending,
    problem: search.isError && !sessionOver(search.error) ? reason(search.error) : null,
    search: (typed: string) => {
      search.mutate(typed, {
        onSuccess: () => {
          setTopic(typed);
        },
      });
    },
    back: () => {
      setTopic('');
      search.reset();
    },
    followed: (site: Site) => {
      setGone(new Set(gone).add(site.key));
    },
  };
}

type Sites = ReturnType<typeof useSites>;

/**
 * The field that finds feeds by a topic. Its words say what the owner gets, feeds to follow,
 * and only then where from: as "Search by topic" with a hint about where it asked and no
 * button, it read as a search of that place (owner's question, 2026-12-10).
 */
function TopicSearch({ sites }: { sites: Sites }) {
  const [typed, setTyped] = useState('');
  const [missing, setMissing] = useState(false);
  return (
    <form
      className="flex flex-col gap-8"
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
      <Button type="submit" size="md" className="self-start" disabled={sites.searching}>
        {sites.searching ? 'Finding…' : 'Find feeds'}
      </Button>
    </form>
  );
}

/** One site: why it is listed, what led to it, and what to do. */
function SiteRow({ site, sites }: { site: Site; sites: Sites }) {
  const queries = useQueryClient();
  // A suggested site's own address, of which the server adds the feed its page names; or the
  // address of the feed that was found.
  const follow = useMutation({
    mutationFn: () => api.addFeed(site.follows),
    onSuccess: (feed) => {
      say(`Following ${feed.title}.`);
      sites.followed(site);
      return Promise.all(
        ['feeds', 'items', 'counts', 'suggestions'].map((key) =>
          queries.invalidateQueries({ queryKey: [key] }),
        ),
      );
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
    <li className="flex flex-col gap-8 border-t border-rule py-16">
      <div className="flex items-start gap-16">
        <div className="flex min-w-0 flex-1 flex-col gap-2">
          <h3 className="font-semibold">{site.name}</h3>
          <span className="text-meta text-mute">
            {[site.name !== site.host && site.host, site.why].filter(Boolean).join(' · ')}
          </span>
          {/* A found feed's own words about itself, as the directory has them. */}
          {site.about && <p className="max-w-[60ch]">{site.about}</p>}
          {site.led.map((line) => (
            <span key={line.item} className="flex min-w-0 gap-8 text-meta text-mute">
              <Link to={itemPlace(line.item)} className="truncate text-ink hover:underline">
                {line.title}
              </Link>
              <span className="whitespace-nowrap">{line.note}</span>
            </span>
          ))}
        </div>
        {!site.found && (
          <Button
            aria-label={`Not interested: ${site.name}`}
            disabled={pass.isPending}
            onClick={() => {
              pass.mutate(true);
            }}
          >
            Not interested
          </Button>
        )}
        <Button
          aria-label={`Follow feed: ${site.name}`}
          disabled={follow.isPending}
          onClick={() => {
            follow.mutate();
          }}
        >
          {follow.isPending ? 'Following…' : 'Follow feed'}
        </Button>
      </div>
      <Wrong>{follow.isError && !sessionOver(follow.error) ? reason(follow.error) : null}</Wrong>
    </li>
  );
}

/** Finding sites to follow, which was on the RSS screen until Discover came (2026-12-28). */
export function SitesToFollow() {
  const sites = useSites();
  return (
    <>
      <TopicSearch sites={sites} />
      {(sites.topic || sites.list.length > 0) && (
        <section aria-label="Sites to follow" className="flex flex-col gap-8">
          <div className="flex items-center gap-16">
            <h2 className="text-read font-semibold">
              {sites.topic ? `Feeds about “${sites.topic}”` : 'Suggested from what you save'}
            </h2>
            {sites.topic && <Button onClick={sites.back}>Back to suggested</Button>}
          </div>
          {sites.list.length === 0 && (
            <p className="text-mute">No feed was found for this topic.</p>
          )}
          <ul className="flex flex-col">
            {sites.list.map((site) => (
              <SiteRow key={site.key} site={site} sites={sites} />
            ))}
          </ul>
        </section>
      )}
      <p className="text-meta text-mute">
        Munim asks a site for nothing until you follow it. Know a feed’s address already?{' '}
        <Link to="/rss" className="text-accent underline underline-offset-2">
          Add it under RSS
        </Link>
        .
      </p>
    </>
  );
}
