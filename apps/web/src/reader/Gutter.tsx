import { useRef, useState } from 'react';
import type { Fact } from '../api/client';
import { AiBadge } from '../ui/atoms';
import { cx } from '../ui/cx';
import { FactCard, FactSign } from './Facts';
import type { Range } from './found';
import { boxesOf, useMeasured } from './Pencil';
import { lanesOf, linesOf, type Box } from './shapes';
import { useReader } from './store';
import type { Marks } from './units';
import { KINDS, LINE, TINT } from './Worth';

/** How wide a card is, unless the text is narrower. */
const [REASON, FACT] = [440, 520];

/**
 * What a model said of a text, beside it: a line along each passage it judged and a sign at
 * each that was checked (owner's request, mocked and approved 2026-12-27). Pointing at a line,
 * or pressing it, tints its words and says why under them. It is the first thing in whatever
 * holds the units, which must be positioned, and adds nothing to the text itself, so places in
 * it stay as they were.
 */
export function Gutter({
  marks,
  from,
  item,
  compact,
}: {
  marks: readonly Marks[];
  /** The number of the first of these units. */
  from: number;
  item: number | undefined;
  /** In a reply there is only the room beside its thread line. */
  compact: boolean;
}) {
  const root = useRef<HTMLDivElement>(null);
  const { state, update } = useReader();
  const [at, setAt] = useState<{ lines: Box[][]; roomy: boolean; width: number }>();
  // The line under the pointer or with the keyboard, and the one a press holds open.
  const [near, setNear] = useState<number | null>(null);
  const [held, setHeld] = useState<number | null>(null);
  const judged = marks.flatMap((unit, n) =>
    (unit.judged ?? []).map((said) => ({ ...said, unit: from + n })),
  );
  // One that runs over several units is one here, with a place in each.
  const checked: { fact: Fact; on: { unit: number; range: Range }[]; first?: true; last?: true }[] =
    [];
  for (const [n, unit] of marks.entries()) {
    for (const { fact, range, first, last } of unit.checked ?? []) {
      let one = checked.find((other) => other.fact.id === fact.id);
      if (!one) checked.push((one = { fact, on: [] }));
      one.on.push({ unit: from + n, range });
      if (first) one.first = true;
      if (last) one.last = true;
    }
  }
  useMeasured(
    root,
    () => {
      const on = root.current?.parentElement;
      if (!on) return;
      const origin = on.getBoundingClientRect();
      const pane = on.closest('.overflow-y-auto')?.getBoundingClientRect();
      setAt({
        lines: [...judged.map((said) => [said]), ...checked.map((said) => said.on)].map((places) =>
          places.flatMap(({ unit, range }) => {
            const words = on.querySelector(`[data-unit="${String(unit)}"]`);
            return words ? linesOf(boxesOf(words, range, origin)) : [];
          }),
        ),
        roomy: !compact && pane !== undefined && origin.left - pane.left >= 38,
        width: origin.width,
      });
    },
    marks,
  );

  const lines = at?.lines ?? [];
  const spans = judged.map((_, n) => {
    const [first, last] = [lines[n]?.[0], lines[n]?.at(-1)];
    return first && last && { top: first.top, bottom: last.bottom };
  });
  const lanes = lanesOf(spans);
  const under = (place: readonly Box[], wide: number) => {
    const last = place.at(-1);
    const left = Math.max(0, Math.min(last?.left ?? 0, (at?.width ?? 0) - wide));
    return { left, top: (last?.bottom ?? 0) + 6 };
  };
  const shown = near ?? held;
  const why = shown === null ? undefined : judged[shown];
  const whyLines = shown === null ? [] : (lines[shown] ?? []);

  // Signs on one line of text stand under each other.
  const size = at?.roomy ? 20 : 14;
  const used: number[] = [];
  const signs = checked.map(({ fact, first }, n) => {
    const line = lines[judged.length + n]?.[0];
    if (!line || !first || fact.status === 'failed') return null;
    // In little room it stands above a line that begins with it, or it would lie over it.
    const over = !at?.roomy && spans.some((span) => span && Math.abs(span.top - line.top) < 4);
    let top = over ? line.top - size + 2 : (line.top + line.bottom - size) / 2;
    while (used.some((other) => Math.abs(other - top) < size + 2)) top += size + 3;
    used.push(top);
    return top;
  });

  return (
    <div
      ref={root}
      data-gutter
      // What is open here lies over the lines and signs of the texts after it.
      className={cx(
        'pointer-events-none absolute inset-0',
        why || checked.some(({ fact }) => fact.id === state.fact) ? 'z-3' : 'z-2',
      )}
    >
      {whyLines.map((line, n) => (
        <Over key={n} line={line} className={why && TINT[why.kind]} />
      ))}
      {checked.flatMap(({ fact }, n) =>
        (lines[judged.length + n] ?? []).map((line, i) => (
          <Over
            key={`${String(fact.id)} ${String(i)}`}
            line={line}
            className={cx(
              fact.status !== 'failed' && 'border-b-2 border-dotted border-ai',
              state.fact === fact.id && 'bg-ai/20',
            )}
          />
        )),
      )}
      {judged.map((said, n) => {
        const span = spans[n];
        const lane = lanes[n] ?? 0;
        if (!span) return null;
        return (
          <button
            key={n}
            type="button"
            data-judged={said.kind}
            aria-label={`${KINDS[said.kind]}: ${said.why}`}
            aria-pressed={held === n}
            style={{
              top: span.top,
              height: span.bottom - span.top,
              left: at?.roomy ? -14 - lane * 8 : -11 - lane * 5,
            }}
            className={cx(
              'pointer-events-auto absolute flex w-8 cursor-pointer justify-center rounded-2',
              shown === n && TINT[said.kind],
            )}
            onPointerEnter={(event) => {
              if (event.pointerType !== 'touch') setNear(n);
            }}
            onPointerLeave={() => {
              setNear(null);
            }}
            onFocus={(event) => {
              if (event.currentTarget.matches(':focus-visible')) setHeld(n);
            }}
            onBlur={() => {
              setHeld(null);
            }}
            onClick={() => {
              setHeld(held === n ? null : n);
            }}
          >
            <span className={LINE[said.kind]} />
          </button>
        );
      })}
      {checked.map(({ fact }, n) => {
        const top = signs[n];
        return (
          // The simpler one is reached from the first, which has the sign.
          typeof top === 'number' &&
          fact.level === 0 && (
            <button
              key={fact.id}
              type="button"
              aria-expanded={state.fact === fact.id}
              aria-label={
                fact.kind === 'explain'
                  ? `Explanation: ${fact.quote}`
                  : `Fact check: ${fact.says || 'searching'}`
              }
              style={{ top, left: at?.roomy ? -38 : -14 }}
              className="pointer-events-auto absolute cursor-pointer rounded-pill before:absolute before:-top-14 before:right-0 before:bottom-0 before:-left-7"
              onClick={() => {
                update({ fact: state.fact === fact.id ? undefined : fact.id });
              }}
            >
              <FactSign fact={fact} small={!at?.roomy} />
            </button>
          )
        );
      })}
      {why && whyLines.length > 0 && (
        <div
          data-why
          style={{ ...under(whyLines, REASON), maxWidth: REASON }}
          className="absolute rounded-8 border border-dim bg-card px-12 py-8 font-sans text-btn leading-read shadow-[0_12px_34px_var(--color-scrim)]"
        >
          <span className="flex items-center gap-8">
            <AiBadge />
            <strong className="font-semibold">{KINDS[why.kind]}</strong>
          </span>
          {why.why}
        </div>
      )}
      {checked.map(({ fact, last }, n) => {
        const place = lines[judged.length + n];
        return (
          item !== undefined &&
          last &&
          state.fact === fact.id &&
          place?.length && (
            <div
              key={fact.id}
              style={{ ...under(place, FACT), width: FACT }}
              className="pointer-events-auto absolute z-1 max-w-full"
            >
              <FactCard key={fact.id} fact={fact} on={{ item }} />
            </div>
          )
        );
      })}
    </div>
  );
}

const Over = ({ line, className }: { line: Box; className: string | undefined }) => (
  <span
    aria-hidden="true"
    style={{
      left: line.left - 2,
      top: line.top,
      width: line.right - line.left + 4,
      height: line.bottom - line.top,
    }}
    className={cx('absolute rounded-2', className)}
  />
);
