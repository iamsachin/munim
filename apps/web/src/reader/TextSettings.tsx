import type { CSSProperties } from 'react';
import { useTheme } from '../settings';
import { FACES, SIZES, SPACINGS, WIDTHS, type ThemeSettings } from '../theme';
import { SectionLabel } from '../ui/atoms';
import { Button } from '../ui/Button';
import { Card } from '../ui/Card';
import { Chip } from '../ui/Chip';

const keys = <T extends object>(o: T) => Object.keys(o) as (keyof T)[];

/**
 * Shows and hides the card below, from the header of the pane an item is read in, as the AI
 * tools are shown and hidden. It is closed until asked for: the text is set once and then read.
 */
export function TextSettingsButton({ shown, toggle }: { shown: boolean; toggle: () => void }) {
  return (
    <Button aria-pressed={shown} title="Font, size, line spacing and width" onClick={toggle}>
      Text
    </Button>
  );
}

/**
 * How an open item's text is set: its typeface, size, line spacing and width (owner's request,
 * 2026-12-06; not in the handoff). Each choice is seen at once in the text under the card, and
 * reaches nothing but an item's own text and its replies.
 */
export function TextSettings() {
  const { theme, setTheme } = useTheme();

  // A row of chips for one of the four. `look` draws a choice as what it gives (owner's request,
  // 2026-12-06): a font's name in that font, a size's at that size.
  const row = <K extends 'face' | 'size' | 'spacing' | 'width'>(
    name: string,
    key: K,
    choices: readonly ThemeSettings[K][],
    look?: (choice: ThemeSettings[K]) => CSSProperties,
  ) => (
    // The name is above its chips, as a field's label is: beside them, the five sizes drawn at
    // their sizes do not fit on a line in a pane of the usual width.
    <div className="flex flex-col gap-4">
      <span id={`text-${key}`} className="text-sm text-mute">
        {name}
      </span>
      <div
        role="group"
        aria-labelledby={`text-${key}`}
        className="flex flex-wrap items-center gap-8"
      >
        {choices.map((choice) => (
          <Chip
            key={choice}
            on={theme[key] === choice}
            style={look?.(choice)}
            onClick={() => {
              setTheme({ [key]: choice });
            }}
          >
            {choice}
          </Chip>
        ))}
      </div>
    </div>
  );

  return (
    <Card aria-labelledby="text-settings" className="gap-8">
      <SectionLabel as="h3" id="text-settings">
        Text
      </SectionLabel>
      {row('Font', 'face', keys(FACES), (face) => ({ fontFamily: FACES[face] }))}
      {row('Size', 'size', keys(SIZES), (size) => ({
        fontSize: `calc(var(--text-sm) * ${String(SIZES[size])})`,
      }))}
      {row('Spacing', 'spacing', keys(SPACINGS))}
      {row('Width', 'width', keys(WIDTHS))}
      <p className="text-meta text-mute">
        For the text of an item and its replies. Kept in this browser only.
      </p>
    </Card>
  );
}
