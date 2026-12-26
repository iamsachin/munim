import { itemPlace } from './links';
import { PaneEdge, PaneFill, usePane } from '../ui/pane';
import { useMutationState } from '@tanstack/react-query';
import { Fragment, useState } from 'react';
import { Link } from 'react-router';
import type { Ask as Asked, Highlight } from '../api/client';
import { useTheme } from '../settings';
import { useKeys } from '../shell/keys';
import { ScreenHeader } from '../shell/ScreenHeader';
import { AiBadge, SectionLabel, SourceTag, Writing } from '../ui/atoms';
import { AiSheet, Card } from '../ui/Card';
import { Chip, SuggestChip } from '../ui/Chip';
import { CITE, CitationRow } from '../ui/CitationRow';
import { cx } from '../ui/cx';
import { Older, useOlder } from '../ui/Older';
import { EmptyState, ErrorState, LoadingRows } from '../ui/States';
import { Cell, RowButton, Table, TableBody, TableHeader, TableRow, Th } from '../ui/Table';
import { AskField } from './AskField';
import { EMPTY } from './copy';
import { within } from './found';
import { Marked } from './Marked';
import { PencilLines, Sign } from './Pencil';
import { drawnWithin, hasLines, isNoted, lineMarks, type Marks } from './units';
import { age, conversations, useAsk, useAsks, useFeeds, useHighlights, useTags } from './queries';
import { RemoveConversation } from './RemoveConversation';
import { SCOPES, useReader } from './store';

/** What a question was asked of, as the answer's card says it. */
const FROM = {
  everything: 'From everything',
  saved: 'From saved',
  week: 'From this week',
  item: 'From open item',
};
const from = ({ scope, named }: Pick<Asked, 'scope' | 'named'>) =>
  scope === 'tag' ? `From the tag ${named}` : scope === 'feed' ? `From ${named}` : FROM[scope];

const TRY = ['Summarize what I saved this week', 'What is new about sync protocols?'];

/** The address of what a citation rests on: its item open in the Stream, at the words quoted. */
const place = (cite: Asked['cites'][number]) =>
  // An item that has since been removed has no number left; the Stream then opens as it is.
  itemPlace(cite.item_id ?? 0, cite.quote, cite.reply);

const COLS = 'grid-cols-[24px_minmax(0,1fr)_72px_36px]';

/**
 * An answer, as far as it has been written. Each of its lines is a unit, as a paragraph of an
 * item is: once the answer is finished, text selected in one can be highlighted, and the
 * highlights made in it are marked.
 */
function Answer({
  asked,
  highlights,
  plain,
}: {
  asked: Asked;
  highlights: readonly Highlight[];
  plain: boolean;
}) {
  const own = highlights.filter((h) => h.ask_id === asked.id);
  // Lines with words, as the server counts them. Said plainly, an answer keeps only the
  // citation marks that have words to show: the rest would all point at the one post named
  // above the conversation.
  const lines = asked.answer
    .split('\n')
    .map((line) =>
      plain
        ? line.replace(/ ?\[(\d+)\]/g, (mark, n) => (asked.cites[Number(n) - 1]?.quote ? mark : ''))
        : line,
    )
    .filter((line) => line.trim());
  const marks = lines.map((line, unit) => lineMarks(line, unit, own));
  return (
    <div
      data-highlight-ask={asked.status === 'answered' ? asked.id : undefined}
      className="relative flex max-w-[60ch] flex-col gap-8 text-prose leading-prose text-pretty"
    >
      {marks.some(hasLines) && <PencilLines marks={marks} />}
      {lines.map((line, unit) => (
        <p
          key={unit}
          data-unit={unit}
          // The model's own knowledge cites nothing, so it stands apart from what does.
          className={cx(line.startsWith(GENERAL) && 'border-t border-dashed border-dim pt-8')}
        >
          <Line text={line} marks={marks[unit]} cite={(n) => citeId(asked.id, n)} />
          {asked.status === 'pending' && unit === lines.length - 1 && <Writing />}
        </p>
      ))}
    </div>
  );
}

const GENERAL = 'From general knowledge:';
const citeId = (ask: number, n: number) => `cite-${String(ask)}-${String(n)}`;

/**
 * A line of an answer, with each source's number a link to it below. The brackets stay in the
 * text, unseen: a highlight is kept by the line's own characters.
 */
function Line({
  text,
  marks,
  cite,
}: {
  text: string;
  marks: Marks | undefined;
  cite: (n: number) => string;
}) {
  let at = 0;
  return text.split(/(\[\d+\]|^From general knowledge:)/).map((piece, k) => {
    const from = at;
    at += piece.length;
    const n = /^\[(\d+)\]$/.exec(piece)?.[1];
    if (n) {
      const id = cite(Number(n));
      // Words with a note can end at a source: its sign stands after the number.
      const ends = drawnWithin(marks?.pencilled ?? [], from, piece.length).filter(
        (mark) => !mark.cut && isNoted(mark.place),
      );
      return (
        <Fragment key={k}>
          <span className="sr-only">[</span>
          <a
            href={`#${id}`}
            aria-label={`Source ${n}`}
            onClick={(e) => {
              e.preventDefault();
              document.getElementById(id)?.focus();
            }}
            className={cx(CITE, 'no-underline hover:bg-ai hover:text-bg')}
          >
            {n}
          </a>
          <span className="sr-only">]</span>
          {ends.map(({ place }) => (
            <Sign key={place.id} place={place} />
          ))}
        </Fragment>
      );
    }
    const words = (
      <Marked
        key={k}
        text={piece}
        found={[]}
        marked={within(marks?.marked ?? [], from, piece.length)}
        pencilled={drawnWithin(marks?.pencilled ?? [], from, piece.length)}
      />
    );
    return piece === GENERAL ? (
      <strong key={k} className="font-semibold">
        {words}
      </strong>
    ) : (
      words
    );
  });
}

/**
 * One question and its answer. `plain` is for a conversation about one post, which is named
 * once above it: the answer then does not say again what it is from.
 */
function Exchange({
  asked,
  highlights,
  plain,
}: {
  asked: Asked;
  highlights: readonly Highlight[];
  plain: boolean;
}) {
  const cites = asked.cites.flatMap((cite, i) =>
    // Said plainly, a citation with no words to show would only repeat the post.
    !plain || cite.quote
      ? [
          <CitationRow
            key={i}
            id={citeId(asked.id, i + 1)}
            index={i + 1}
            src={cite.source}
            icon={cite.icon}
            title={plain ? undefined : cite.title}
            quote={cite.quote}
            // Words from a reply are said with who wrote them.
            from={cite.who || cite.origin}
            to={cite.item_id === null ? undefined : place(cite)}
          />,
        ]
      : [],
  );
  return (
    <>
      <div className="max-w-4/5 self-end rounded-8 bg-card px-16 py-8 text-prose">
        {asked.question}
      </div>
      {asked.answer ? (
        <AiSheet under={cites.length > 0 && <div>{cites}</div>}>
          <div className="flex items-center gap-8">
            <AiBadge />
            {!plain && (
              <span className="text-code text-mute">
                {from(asked)}
                {cites.length > 0 &&
                  ` · ${String(cites.length)} ${cites.length === 1 ? 'source' : 'sources'}`}
              </span>
            )}
            {asked.status === 'pending' && (
              <span role="status" className="text-code text-mute">
                · writing
              </span>
            )}
          </div>
          <Answer asked={asked} highlights={highlights} plain={plain} />
        </AiSheet>
      ) : (
        // Munim's own words, not a model's: no badge and no ground.
        <Card>
          {asked.problem ? (
            <div className="text-prose leading-prose text-pretty">{asked.problem}</div>
          ) : (
            <div role="status" className="flex items-center gap-8 text-prose text-mute">
              <Writing /> Waiting for the answer.
            </div>
          )}
        </Card>
      )}
    </>
  );
}

/**
 * What was asked, as a list of conversations with the open one beside it. The questions about
 * one post are one conversation, named by the post; a question about nothing in particular
 * starts its own, named by the question. A question goes to the server, where the worker puts
 * it to the model the owner chose for Ask; the answer appears as it is written, with the items
 * it rests on, and a passage of it can be highlighted like any other text.
 */
export function Ask() {
  const { state, update } = useReader();
  const { theme } = useTheme();
  const ask = useAsk();
  const older = useOlder(50);
  const asks = useAsks(older.ask);
  const tags = useTags();
  const feeds = useFeeds();
  const highlights = useHighlights();
  // Ages are worked out against one moment, so they do not change while the screen is open.
  const [now] = useState(() => Date.now());
  const [pane, paneGrid] = usePane('ask', 320);
  // Questions that never reached the server, so are not in its list: they are said here.
  const unsent = useMutationState({
    filters: { mutationKey: ['ask'], status: 'error' },
    select: (mutation) => (mutation.state.variables as { question: string }).question,
  });

  const groups = conversations(asks.data ?? []);
  // The open conversation is the one chosen, if it is still listed; otherwise the latest.
  const current = groups.find((group) => group[0]?.id === state.conversation) ?? groups[0];
  const first = current?.[0];
  const last = current?.at(-1);
  const move = (step: number) => {
    const at = current ? groups.indexOf(current) : 0;
    const next = groups[Math.min(groups.length - 1, Math.max(0, at + step))];
    if (next) update({ conversation: next[0]?.id });
  };
  useKeys(
    {
      j: () => {
        move(1);
      },
      k: () => {
        move(-1);
      },
      f: pane.toggle,
    },
    theme.shortcuts === 'On',
  );

  return (
    <main className="flex min-h-0 flex-1 flex-col">
      <ScreenHeader title="Ask">
        <span className="mr-4 text-sm text-mute">Ask about</span>
        {SCOPES.map((s) => (
          <Chip
            key={s}
            on={state.scope === s}
            onClick={() => {
              update({
                scope: s,
                // The first is picked until another is, so that a question can be sent at once.
                ...(s === 'Tag' && { tag: state.tag ?? tags.data?.[0]?.name }),
                ...(s === 'Feed' && { feed: state.feed ?? feeds.data?.[0]?.id }),
              });
            }}
          >
            {s}
          </Chip>
        ))}
        <span className="ml-auto">
          <PaneFill pane={pane} />
        </span>
        {(state.scope === 'Tag' || state.scope === 'Feed') && (
          <div
            role="group"
            aria-label={state.scope === 'Tag' ? 'Which tag' : 'Which feed'}
            className="flex max-h-120 basis-full flex-wrap gap-8 overflow-y-auto pt-8"
          >
            {state.scope === 'Tag'
              ? tags.data?.map(({ name }) => (
                  <Chip
                    key={name}
                    on={state.tag === name}
                    onClick={() => {
                      update({ tag: name });
                    }}
                  >
                    {name}
                  </Chip>
                ))
              : feeds.data?.map(({ id, title }) => (
                  <Chip
                    key={id}
                    on={state.feed === id}
                    onClick={() => {
                      update({ feed: id });
                    }}
                  >
                    {title}
                  </Chip>
                ))}
            {(state.scope === 'Tag' ? tags : feeds).data?.length === 0 && (
              <span className="text-mute">
                {state.scope === 'Tag' ? 'Nothing is tagged yet.' : 'No feeds yet.'}
              </span>
            )}
          </div>
        )}
      </ScreenHeader>
      <div
        ref={paneGrid}
        style={pane.style}
        className={cx(
          'grid min-h-0 flex-1',
          pane.filled
            ? 'grid-cols-1'
            : pane.width === null
              ? 'grid-cols-[minmax(0,1fr)_minmax(0,1.2fr)]'
              : 'grid-cols-[minmax(320px,1fr)_minmax(0,var(--pane))]',
        )}
      >
        <div className={cx('flex min-h-0 min-w-0 flex-col', pane.filled && 'hidden')}>
          <Table label="Conversations" className="flex min-h-0 flex-1 flex-col">
            <TableHeader className={COLS}>
              <Th>
                <span className="sr-only">Source</span>
              </Th>
              <Th>Conversation</Th>
              <Th className="text-right">Messages</Th>
              <Th className="text-right">Age</Th>
            </TableHeader>
            <TableBody className="min-h-0 flex-1 overflow-y-auto">
              {groups.map((group) => {
                const about = group[0]?.about;
                // Each question is a message, and so is each answer that has come.
                const messages =
                  group.length + group.filter((asked) => asked.status !== 'pending').length;
                return (
                  <TableRow
                    key={group[0]?.id}
                    selected={group === current}
                    className={cx(COLS, 'min-h-44 items-center')}
                  >
                    <Cell>{about && <SourceTag src={about.source} icon={about.icon} />}</Cell>
                    <Cell className="flex min-w-0">
                      <RowButton
                        onClick={() => {
                          update({ conversation: group[0]?.id });
                        }}
                        className="min-w-0 flex-1 truncate"
                      >
                        {about?.title ?? group[0]?.question}{' '}
                        <span className="pl-8 text-meta text-mute">
                          {about?.origin ?? (group[0] && from(group[0]))}
                        </span>
                      </RowButton>
                    </Cell>
                    <Cell className="text-right text-meta text-mute">{messages}</Cell>
                    <Cell className="text-right text-meta text-mute">
                      {age(group.at(-1)?.asked_at ?? '', now)}
                    </Cell>
                  </TableRow>
                );
              })}
              {asks.isPending && (
                <div role="row">
                  <Cell>
                    <LoadingRows what="what was asked" rows={3} />
                  </Cell>
                </div>
              )}
              {asks.isError && (
                <div role="row">
                  <Cell>
                    <ErrorState what="what was asked" onRetry={() => void asks.refetch()} />
                  </Cell>
                </div>
              )}
              {asks.data?.length === 0 && (
                <div role="row">
                  <Cell className="px-16">
                    <EmptyState compact>{EMPTY.asks}</EmptyState>
                  </Cell>
                </div>
              )}
              <Older
                older={older}
                held={asks.data?.length}
                noun="questions"
                busy={asks.isPlaceholderData}
              />
            </TableBody>
          </Table>
          <div className="flex flex-col gap-8 border-t border-line px-16 py-8">
            {unsent.map((question, n) => (
              <div key={n} role="alert" className="text-note text-a3">
                “{question}” could not be sent. Ask it again.
              </div>
            ))}
            <div className="flex flex-wrap items-center gap-8">
              <SectionLabel>Try</SectionLabel>
              {TRY.map((t) => (
                <SuggestChip
                  key={t}
                  onClick={() => {
                    ask(t);
                  }}
                >
                  {t}
                </SuggestChip>
              ))}
            </div>
          </div>
        </div>

        <section
          aria-label="Conversation"
          className={cx(
            'relative flex min-h-0 min-w-0 flex-col gap-16 border-l border-line bg-panel p-16',
            // Expanded, the text keeps a line length that is easy to read, in the middle.
            pane.filled && 'px-[max(14px,calc((100%-88ch)/2))]',
          )}
        >
          <PaneEdge pane={pane} />
          {first && last && (
            <>
              {/* What it is about, if it is about an item, and the way to remove it. */}
              <div className="flex items-center gap-8 text-meta text-mute">
                {first.about && (
                  <>
                    <SourceTag src={first.about.source} icon={first.about.icon} inheritSize />
                    <span className="min-w-0 truncate">{first.about.origin}</span>
                  </>
                )}
                <span className="ml-auto">
                  <RemoveConversation ids={current.map((asked) => asked.id)} />
                </span>
              </div>
              {first.about && (
                <>
                  <h2 className="text-title leading-title font-semibold text-pretty">
                    {/* The post itself, open in the Stream. */}
                    <Link
                      to={`/stream?item=${String(first.about.item_id)}`}
                      className="hover:underline"
                    >
                      {first.about.title}
                    </Link>
                  </h2>
                </>
              )}
              {/* Reversed, so that it opens at its latest answer and stays there as that
                  answer is written; the margin keeps a short conversation at the top. */}
              <div
                // It scrolls, so the keyboard must be able to reach it.
                // eslint-disable-next-line jsx-a11y/no-noninteractive-tabindex
                tabIndex={0}
                className="flex min-h-0 flex-1 flex-col-reverse overflow-y-auto"
              >
                <div className="mb-auto flex flex-col gap-8">
                  {current.map((asked) => (
                    <Exchange
                      key={asked.id}
                      asked={asked}
                      highlights={highlights.data ?? []}
                      plain={first.about !== null}
                    />
                  ))}
                </div>
              </div>
              {/* Once the last answer is in, the conversation can be carried on. */}
              {last.status !== 'pending' && (
                <AskField
                  // Emptied when another conversation is opened.
                  key={first.id}
                  label="Ask a follow-up"
                  name={`Ask a follow-up to: ${first.about?.title ?? first.question}`}
                  onAsk={(question) => ask(question, undefined, undefined, last)}
                />
              )}
            </>
          )}
        </section>
      </div>
    </main>
  );
}
