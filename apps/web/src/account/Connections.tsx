import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { useEffect, useRef, useState } from 'react';
import { Link } from 'react-router';
import { api, reason, sessionOver, sourceIcon, type Checks, type YouTube } from '../api/client';
import { useBookMail } from '../reader/bookQueries';
import {
  age,
  useFeeds,
  useForgetX,
  useHackerNews,
  useNewsletters,
  useSetHackerNews,
  useSetXToken,
  useX,
} from '../reader/queries';
import { say } from '../shell/Undo';
import { SectionLabel, SourceTag, StatusDot } from '../ui/atoms';
import { Button, buttonClass } from '../ui/Button';
import { Confirm } from '../ui/Confirm';
import { Field, Wrong } from '../ui/Field';
import { Input } from '../ui/Input';
import { Cell, Table, TableHeader, TableRow, Th } from '../ui/Table';
import { BookMailPanel } from './BookMail';
import { NewslettersPanel } from './Newsletters';

const COLS = 'grid-cols-[34px_104px_minmax(64px,1fr)_minmax(0,130px)_84px_104px_156px]';

type Checked = Checks['checking'][number];
/** What each source's own state is kept under, to be read again once it has been checked. */
const READ_AGAIN: Record<Checked, string[]> = {
  HN: ['hacker-news'],
  YT: ['youtube'],
  RSS: ['feeds'],
  NL: ['newsletters'],
};

/**
 * When a source was last checked, and a way to have it checked now (once in five minutes, which
 * the server sees to). X has none: it charges for each search.
 */
function Synced({ source, name, ago }: { source: Checked; name: string; ago: string }) {
  const queries = useQueryClient();
  const checks = useQuery({
    queryKey: ['checks'],
    queryFn: api.checks,
    // Looked at again while one is under way, so that its end is seen.
    refetchInterval: (query) => (query.state.data?.checking.length ? 2000 : false),
  });
  const check = useMutation({
    mutationFn: () => api.checkSource(source),
    onSuccess: (now) => {
      queries.setQueryData(['checks'], now);
    },
    onError: (error) => {
      if (!sessionOver(error)) say(reason(error));
    },
  });
  const checking = checks.data?.checking.includes(source) ?? false;
  const was = useRef(false);
  useEffect(() => {
    if (was.current && !checking) {
      for (const key of [...READ_AGAIN[source], 'items', 'counts', 'activity'])
        void queries.invalidateQueries({ queryKey: [key] });
    }
    was.current = checking;
  }, [checking, queries, source]);
  return (
    <span className="flex flex-col items-start gap-4">
      <span role="status">{checking ? 'Checking' : ago}</span>
      <Button
        aria-label={`Check now: ${name}`}
        disabled={checking || check.isPending}
        onClick={() => {
          check.mutate();
        }}
      >
        Check now
      </Button>
    </span>
  );
}

/** Every row is what the server says. A source Munim cannot read says so, and why. */
export function Connections() {
  const hackerNews = useHackerNews();
  const setHackerNews = useSetHackerNews();
  const feeds = useFeeds();
  const [now] = useState(() => Date.now());
  const queries = useQueryClient();
  const youtube = useQuery({ queryKey: ['youtube'], queryFn: api.youtube });
  const [settingUp, setSettingUp] = useState(false);
  const x = useX();
  const forgetX = useForgetX();
  const [settingUpX, setSettingUpX] = useState(false);
  const newsletters = useNewsletters();
  const [managing, setManaging] = useState(false);
  const bookMail = useBookMail();
  const [managingBooks, setManagingBooks] = useState(false);
  // Disconnecting loses a sign-in or a token that takes real work to give again: it asks first.
  const [asking, setAsking] = useState<'youtube' | 'x' | null>(null);
  const disconnect = useMutation({
    mutationFn: api.disconnectYouTube,
    onSuccess: (state) => {
      queries.setQueryData(['youtube'], state);
    },
  });
  /** "2 min ago", as the handoff words it, from the app's short ages ("2m", "3h", "2d"). */
  const ago = (at: string | null | undefined) => {
    const short = at ? age(at, now) : '';
    const unit = short.endsWith('m') ? 'min' : short.slice(-1);
    if (short === '0m') return 'Just now';
    return short ? `${short.slice(0, -1)} ${unit} ago` : '';
  };
  const yt = youtube.data;
  const hn = hackerNews.data;

  // What is wrong with each, if anything is: it could not be read or changed, or its last fetch
  // failed.
  const hnTrouble = hackerNews.isError
    ? 'Could not load'
    : setHackerNews.isError
      ? 'Could not change'
      : hn?.enabled && hn.problem
        ? 'Not syncing'
        : '';
  const ytTrouble = youtube.isError
    ? 'Could not load'
    : disconnect.isError
      ? 'Could not change'
      : yt?.connected && yt.problem
        ? 'Not syncing'
        : '';
  const failing = feeds.data?.filter((feed) => feed.problem).length ?? 0;
  const count = feeds.data?.length ?? 0;
  // Feeds are fetched one by one; the row shows when the latest of them was.
  const fetched = feeds.data
    ?.map((feed) => feed.fetched_at)
    .filter((at) => at != null)
    .sort()
    .at(-1);

  return (
    <main className="flex min-h-0 flex-1 flex-col overflow-y-auto">
      <div className="flex items-baseline gap-16 border-b border-line px-16 py-16">
        <title>Connections · Munim</title>
        <h1 className="text-title font-semibold">Connections</h1>
        <span className="text-note text-mute">
          Sign-ins to sources are sealed on the server and never sent to the browser.
        </span>
      </div>
      <Table label="Connections" className="max-w-1200">
        <TableHeader className={COLS}>
          <Th>
            <span className="sr-only">Code</span>
          </Th>
          <Th>Source</Th>
          <Th>Account</Th>
          <Th>Access</Th>
          <Th>Last sync</Th>
          <Th>Status</Th>
          <Th>
            <span className="sr-only">Actions</span>
          </Th>
        </TableHeader>

        <TableRow pad={6} hover={false} className={`${COLS} items-center`}>
          <Cell>
            <SourceTag src="HN" icon={sourceIcon('HN')} />
          </Cell>
          <Cell className="font-semibold">Hacker News</Cell>
          <Cell className="text-sm text-mute">Front page</Cell>
          <Cell className="text-note text-mute">Read</Cell>
          <Cell className="text-meta text-mute">
            {hn?.enabled && <Synced source="HN" name="Hacker News" ago={ago(hn.synced_at)} />}
          </Cell>
          <Cell
            className="flex items-center gap-8 text-note"
            title={hnTrouble === 'Not syncing' ? hn?.problem : undefined}
          >
            <StatusDot tone={hn?.enabled && !hnTrouble ? 'ok' : 'a3'} />
            {hnTrouble ||
              (hackerNews.isPending ? 'Checking' : hn?.enabled ? 'Connected' : 'Disconnected')}
          </Cell>
          <Cell className="justify-self-end">
            <Button
              danger={hn?.enabled === true}
              size="md"
              aria-label={`${hn?.enabled ? 'Disconnect' : 'Connect'} Hacker News`}
              disabled={!hn || setHackerNews.isPending}
              onClick={() => {
                setHackerNews.mutate(!hn?.enabled);
              }}
            >
              {hn?.enabled ? 'Disconnect' : 'Connect'} Hacker News
            </Button>
          </Cell>
        </TableRow>

        <TableRow pad={6} hover={false} className={`${COLS} items-center`}>
          <Cell>
            <SourceTag src="YT" icon={sourceIcon('YT')} />
          </Cell>
          <Cell className="font-semibold">YouTube</Cell>
          <Cell className="truncate text-sm text-mute">
            {yt?.connected ? yt.account : yt?.configured ? 'Ready to connect' : 'Not set up'}
          </Cell>
          <Cell className="text-note text-mute">Read</Cell>
          <Cell className="text-meta text-mute">
            {yt?.connected && <Synced source="YT" name="YouTube" ago={ago(yt.synced_at)} />}
          </Cell>
          <Cell
            className="flex items-center gap-8 text-note"
            title={ytTrouble === 'Not syncing' ? yt?.problem : undefined}
          >
            <StatusDot tone={yt?.connected && !ytTrouble ? 'ok' : 'a3'} />
            {ytTrouble ||
              (youtube.isPending ? 'Checking' : yt?.connected ? 'Connected' : 'Disconnected')}
          </Cell>
          <Cell className="justify-self-end">
            {yt?.connected ? (
              <Button
                danger
                size="md"
                aria-label="Disconnect YouTube"
                disabled={disconnect.isPending}
                onClick={() => {
                  disconnect.reset();
                  setAsking('youtube');
                }}
              >
                Disconnect YouTube
              </Button>
            ) : yt?.configured && yt.redirect_ok ? (
              // A link, not a call: the browser itself goes to Google and comes back.
              <a
                href="/api/sources/youtube/start"
                aria-label="Connect YouTube"
                className={buttonClass({ size: 'md' })}
              >
                Connect YouTube
              </a>
            ) : (
              <Button
                size="md"
                aria-label="Set up YouTube"
                aria-expanded={settingUp}
                disabled={!yt}
                onClick={() => {
                  setSettingUp(true);
                }}
              >
                Set up YouTube
              </Button>
            )}
          </Cell>
        </TableRow>

        {/* Feeds are added and removed one by one on the RSS screen; this row sums them up. */}
        <TableRow pad={6} hover={false} className={`${COLS} items-center`}>
          <Cell>
            <SourceTag src="RSS" />
          </Cell>
          <Cell className="font-semibold">RSS</Cell>
          <Cell className="text-sm text-mute">
            {feeds.data ? `${String(count)} ${count === 1 ? 'feed' : 'feeds'}` : ''}
          </Cell>
          <Cell className="text-note text-mute">Read</Cell>
          <Cell className="text-meta text-mute">
            {count > 0 && <Synced source="RSS" name="RSS" ago={ago(fetched)} />}
          </Cell>
          <Cell
            className="flex items-center gap-8 text-note"
            title={
              failing ? `${String(failing)} of ${String(count)} could not be refreshed` : undefined
            }
          >
            <StatusDot
              tone={count > 0 && !failing ? 'ok' : feeds.data && !failing ? 'line' : 'a3'}
            />
            {feeds.isError
              ? 'Could not load'
              : feeds.isPending
                ? 'Checking'
                : failing
                  ? 'Not syncing'
                  : count > 0
                    ? 'Connected'
                    : 'No feeds yet'}
          </Cell>
          <Cell className="justify-self-end">
            <Link to="/rss" aria-label="Manage feeds" className={buttonClass({ size: 'md' })}>
              Manage feeds
            </Link>
          </Cell>
        </TableRow>

        {/* Newsletters arrive by email. The key and address are set where Munim is installed. */}
        <TableRow pad={6} hover={false} className={`${COLS} items-center`}>
          <Cell>
            <SourceTag src="NL" />
          </Cell>
          <Cell className="font-semibold">Newsletters</Cell>
          <Cell className="truncate text-sm text-mute">
            {newsletters.data?.set_up ? newsletters.data.address : 'Not set up'}
          </Cell>
          <Cell className="text-note text-mute">Receives mail</Cell>
          <Cell className="text-meta text-mute">
            {newsletters.data?.set_up && (
              <Synced source="NL" name="Newsletters" ago={ago(newsletters.data.synced_at)} />
            )}
          </Cell>
          <Cell
            className="flex items-center gap-8 text-note"
            title={newsletters.data?.problem || undefined}
          >
            <StatusDot
              tone={
                newsletters.isError || newsletters.data?.problem
                  ? 'a3'
                  : newsletters.data?.set_up
                    ? 'ok'
                    : 'line'
              }
            />
            {newsletters.isError
              ? 'Could not load'
              : newsletters.isPending
                ? 'Checking'
                : !newsletters.data.set_up
                  ? 'Not set up'
                  : newsletters.data.problem
                    ? 'Not syncing'
                    : 'Connected'}
          </Cell>
          <Cell className="justify-self-end">
            <Button
              size="md"
              aria-label={newsletters.data?.set_up ? 'Manage newsletters' : 'Set up newsletters'}
              aria-expanded={managing}
              disabled={!newsletters.data}
              onClick={() => {
                setManaging(!managing);
              }}
            >
              {newsletters.data?.set_up ? 'Manage newsletters' : 'Set up newsletters'}
            </Button>
          </Cell>
        </TableRow>

        {/* Books come by email too, to an address and from senders chosen here. */}
        <TableRow pad={6} hover={false} className={`${COLS} items-center`}>
          <Cell>
            <svg
              viewBox="0 0 24 24"
              fill="currentColor"
              aria-hidden="true"
              className="size-24 text-a2"
            >
              <path d="M1 4h7.5l3.5 2 3.5-2H23v16h-7.5L12 22l-3.5-2H1zM3 6v12h6l2 1.1V7.700L8 6zM16 6l-3 1.700v11.400l2-1.1h6V6z" />
            </svg>
          </Cell>
          <Cell className="font-semibold">Books by mail</Cell>
          <Cell className="truncate text-sm text-mute">
            {bookMail.data?.address || 'Not set up'}
          </Cell>
          <Cell className="text-note text-mute">Receives mail</Cell>
          <Cell />
          <Cell
            className="flex items-center gap-8 text-note"
            title={bookMail.data?.problem || undefined}
          >
            <StatusDot
              tone={
                bookMail.isError || bookMail.data?.problem
                  ? 'a3'
                  : bookMail.data?.address
                    ? 'ok'
                    : 'line'
              }
            />
            {bookMail.isError
              ? 'Could not load'
              : bookMail.isPending
                ? 'Checking'
                : !bookMail.data.address
                  ? 'Not set up'
                  : bookMail.data.problem
                    ? 'Last book failed'
                    : 'Connected'}
          </Cell>
          <Cell className="justify-self-end">
            <Button
              size="md"
              aria-expanded={managingBooks}
              disabled={!bookMail.data}
              onClick={() => {
                setManagingBooks(!managingBooks);
              }}
            >
              {bookMail.data?.address ? 'Manage books by mail' : 'Set up books by mail'}
            </Button>
          </Cell>
        </TableRow>

        {/* X is read only for watches, with a token from the owner's own developer app. */}
        <TableRow pad={6} hover={false} className={`${COLS} items-center`}>
          <Cell>
            <SourceTag src="X" />
          </Cell>
          <Cell className="font-semibold">X</Cell>
          <Cell className="truncate text-sm text-mute">
            {x.data?.connected ? `Token ending ${x.data.tail}` : 'Not set up'}
          </Cell>
          <Cell className="text-note text-mute">Watches only</Cell>
          <Cell className="text-meta text-mute">
            {x.data?.connected ? ago(x.data.synced_at) : ''}
          </Cell>
          <Cell className="flex items-center gap-8 text-note" title={x.data?.problem || undefined}>
            <StatusDot tone={x.data?.connected && !x.data.problem && !x.isError ? 'ok' : 'a3'} />
            {x.isError
              ? 'Could not load'
              : forgetX.isError
                ? 'Could not change'
                : x.isPending
                  ? 'Checking'
                  : !x.data.connected
                    ? 'Disconnected'
                    : x.data.problem
                      ? 'Not syncing'
                      : 'Connected'}
          </Cell>
          <Cell className="justify-self-end">
            {x.data?.connected ? (
              <Button
                danger
                size="md"
                aria-label="Disconnect X"
                disabled={forgetX.isPending}
                onClick={() => {
                  forgetX.reset();
                  setAsking('x');
                }}
              >
                Disconnect X
              </Button>
            ) : (
              <Button
                size="md"
                aria-label="Set up X"
                aria-expanded={settingUpX}
                disabled={!x.data}
                onClick={() => {
                  setSettingUpX(true);
                }}
              >
                Set up X
              </Button>
            )}
          </Cell>
        </TableRow>
      </Table>
      {asking === 'youtube' && (
        <Confirm
          label="Disconnect YouTube"
          title="Disconnect YouTube?"
          action="Disconnect YouTube"
          busy={disconnect.isPending}
          error={
            disconnect.isError && !sessionOver(disconnect.error) ? reason(disconnect.error) : null
          }
          onConfirm={() => {
            disconnect.mutate(undefined, {
              onSuccess: () => {
                setAsking(null);
              },
            });
          }}
          onClose={() => {
            setAsking(null);
          }}
        >
          Munim stops reading your subscriptions and forgets the sign-in. To connect again you sign
          in to Google again.
        </Confirm>
      )}
      {asking === 'x' && (
        <Confirm
          label="Disconnect X"
          title="Disconnect X?"
          action="Disconnect X"
          busy={forgetX.isPending}
          error={forgetX.isError && !sessionOver(forgetX.error) ? reason(forgetX.error) : null}
          onConfirm={() => {
            forgetX.mutate(undefined, {
              onSuccess: () => {
                setAsking(null);
              },
            });
          }}
          onClose={() => {
            setAsking(null);
          }}
        >
          Munim forgets the token and stops searching X for your watches. To connect again you paste
          the token again.
        </Confirm>
      )}
      {/* What is not built has no row and no button that cannot be pressed: it is said in words. */}
      <p className="px-16 py-16 text-note text-mute">
        Calendar, Mail and Budget are planned and not built yet
      </p>
      {/* Shown while setting up, and whenever there is something to say about the sign-in. */}
      {yt && (settingUp || yt.problem || (yt.configured && !yt.connected)) && (
        <YouTubeSetup
          state={yt}
          open={settingUp}
          onClose={() => {
            setSettingUp(false);
          }}
        />
      )}
      {/* Shown when asked for, and whenever collecting has failed. */}
      {newsletters.data && (managing || newsletters.data.problem) && (
        <NewslettersPanel state={newsletters.data} now={now} />
      )}
      {bookMail.data && managingBooks && <BookMailPanel state={bookMail.data} />}
      {/* Shown while setting up, and whenever X has something to say. */}
      {x.data && ((settingUpX && !x.data.connected) || x.data.problem) && (
        <XSetup
          problem={x.data.problem}
          entering={!x.data.connected}
          onClose={() => {
            setSettingUpX(false);
          }}
        />
      )}
    </main>
  );
}

/** Where the owner pastes the token of their X developer app, with what it will be used for. */
function XSetup({
  problem,
  entering,
  onClose,
}: {
  problem: string;
  entering: boolean;
  onClose: () => void;
}) {
  const [token, setToken] = useState('');
  const [missing, setMissing] = useState(false);
  const save = useSetXToken();

  return (
    <section aria-label="X setup" className="flex max-w-760 flex-col gap-8 px-16 py-16">
      <SectionLabel as="h2">X</SectionLabel>
      {problem && (
        <p role="status" className="text-a3">
          {problem}
        </p>
      )}
      {entering && (
        <>
          <p className="text-pretty text-mute">
            Munim reads X only for watches. A keyword or a person you switch on for X, on the
            Watches screen, is searched there once a day, and at most 10 posts come back. X charges
            your developer account for each post it returns. Create an app in X&apos;s developer
            console, buy credits there, and paste the app&apos;s Bearer Token here. Posts from X are
            not sent to an AI model.
          </p>
          <form
            className="flex flex-col gap-16"
            onSubmit={(e) => {
              e.preventDefault();
              setMissing(!token.trim());
              if (!token.trim() || save.isPending) return;
              save.mutate(token.trim(), {
                onSuccess: () => {
                  setToken('');
                  onClose();
                },
              });
            }}
          >
            <Field
              label="Bearer Token"
              hint="From your app in X\u2019s developer console"
              error={
                missing
                  ? 'Paste the Bearer Token'
                  : save.isError && !sessionOver(save.error)
                    ? reason(save.error)
                    : null
              }
            >
              <Input
                size="md"
                type="password"
                autoComplete="off"
                aria-label="X Bearer Token"
                value={token}
                onChange={(e) => {
                  setToken(e.target.value);
                  setMissing(false);
                }}
              />
            </Field>
            <div className="flex gap-8">
              <Button type="submit" size="md" disabled={save.isPending}>
                Save token
              </Button>
              <Button size="md" onClick={onClose}>
                Cancel
              </Button>
            </div>
          </form>
        </>
      )}
    </section>
  );
}

/**
 * What YouTube needs before it can be connected, and what went wrong if something did. Each
 * install signs in through a Google Cloud project of the owner's own, so its client ID and
 * secret are entered here; the server seals them.
 */
function YouTubeSetup({
  state,
  open,
  onClose,
}: {
  state: YouTube;
  open: boolean;
  onClose: () => void;
}) {
  const queries = useQueryClient();
  const [id, setId] = useState('');
  const [secret, setSecret] = useState('');
  const [missing, setMissing] = useState(false);
  const save = useMutation({
    mutationFn: api.setYouTubeCredentials,
    onSuccess: (saved) => {
      queries.setQueryData(['youtube'], saved);
      setId('');
      setSecret('');
      onClose();
    },
  });
  const entering = open || !state.configured;

  return (
    <section aria-label="YouTube setup" className="flex max-w-760 flex-col gap-8 px-16 py-16">
      <SectionLabel as="h2">YouTube</SectionLabel>
      {state.problem && (
        <p role="status" className="text-a3">
          {state.problem}
        </p>
      )}
      {!state.connected && (
        <>
          <p className="text-pretty text-mute">
            Munim reads your subscriptions by signing in to Google as you, with read-only access,
            through a Google Cloud project of your own. In that project, switch on the YouTube Data
            API and create an OAuth client of the type &quot;Web application&quot; with this
            redirect address:
          </p>
          <p className="font-mono text-note wrap-anywhere">{state.redirect_uri}</p>
          {!state.redirect_ok && (
            <p className="text-a3">
              Google only sends people back to an https address, or to this machine. Open Munim over
              https to connect YouTube.
            </p>
          )}
          {entering ? (
            <form
              className="flex max-w-420 flex-col gap-16"
              onSubmit={(e) => {
                e.preventDefault();
                setMissing(!id.trim() || !secret.trim());
                if (id.trim() && secret.trim() && !save.isPending) {
                  save.mutate({ client_id: id, client_secret: secret });
                }
              }}
            >
              <Wrong>
                {missing
                  ? 'Paste both the client ID and the client secret'
                  : save.isError && !sessionOver(save.error)
                    ? reason(save.error)
                    : null}
              </Wrong>
              <Field label="Client ID">
                <Input
                  size="md"
                  aria-label="Client ID"
                  autoComplete="off"
                  value={id}
                  onChange={(e) => {
                    setId(e.target.value);
                    setMissing(false);
                  }}
                />
              </Field>
              <Field label="Client secret">
                <Input
                  size="md"
                  type="password"
                  aria-label="Client secret"
                  autoComplete="off"
                  value={secret}
                  onChange={(e) => {
                    setSecret(e.target.value);
                    setMissing(false);
                  }}
                />
              </Field>
              <div className="flex gap-8">
                <Button type="submit" size="md" disabled={save.isPending}>
                  Save ID and secret
                </Button>
                <Button size="md" onClick={onClose}>
                  Cancel
                </Button>
              </div>
            </form>
          ) : (
            <p className="text-mute">The client ID and secret are saved.</p>
          )}
          <p className="text-sm text-mute">
            While the Google project is in testing, Google ends the sign-in after 7 days and you
            connect again.
          </p>
        </>
      )}
    </section>
  );
}
