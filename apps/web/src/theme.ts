export const ACCENTS = {
  Amber: 'oklch(0.82 0.13 75)',
  Blue: 'oklch(0.76 0.12 250)',
  Green: 'oklch(0.82 0.13 155)',
  Coral: 'oklch(0.76 0.13 25)',
  Gray: 'oklch(0.9 0.008 255)',
} as const;

export const DENSITIES = { Compact: 1, Comfortable: 1.7, Roomy: 2.4 } as const;

export const THEMES = { Dark: 'dark', Light: 'light' } as const;

/** Single-key shortcuts can be switched off, for people whose input method types stray keys. */
export const SHORTCUTS = { On: true, Off: false } as const;

/*
 * How an open item's text is set, which is the owner's to choose (2026-12-06). It reaches the
 * text of an item and its replies and nothing else: lists, labels and buttons keep the one
 * typeface and the designed sizes. `Normal` and `Sans` are the design's own.
 */
export const FACES = {
  Sans: "'IBM Plex Sans', system-ui, sans-serif",
  Serif: "'IBM Plex Serif', Georgia, serif",
  System: 'system-ui, sans-serif',
} as const;
/** Times the designed sizes: an article's 15 px is 13.5, 15, 16.5, 18 and 20. */
export const SIZES = { Small: 0.9, Normal: 1, Large: 1.1, Larger: 1.2, Largest: 4 / 3 } as const;
/** Added to the designed line heights (1.65 for an article, 1.45 for a reply). */
export const SPACINGS = { Tight: -0.15, Normal: 0, Loose: 0.2 } as const;
/** The longest line of an article, in characters of its own size. */
export const WIDTHS = { Narrow: '48ch', Normal: '60ch', Wide: '76ch' } as const;

export interface ThemeSettings {
  theme: keyof typeof THEMES;
  accent: keyof typeof ACCENTS;
  density: keyof typeof DENSITIES;
  shortcuts: keyof typeof SHORTCUTS;
  face: keyof typeof FACES;
  size: keyof typeof SIZES;
  spacing: keyof typeof SPACINGS;
  width: keyof typeof WIDTHS;
}

export const DEFAULT_THEME: ThemeSettings = {
  theme: 'Dark',
  accent: 'Amber',
  density: 'Comfortable',
  shortcuts: 'On',
  face: 'Sans',
  size: 'Normal',
  spacing: 'Normal',
  width: 'Normal',
};

/** Writes the hooks styles.css reads: data-theme, --accent, --dn, and --read-* for an item's text. */
export function applyTheme(
  settings: ThemeSettings,
  root: Pick<HTMLElement, 'dataset' | 'style'> = document.documentElement,
) {
  root.dataset.theme = THEMES[settings.theme];
  root.style.setProperty('--accent', ACCENTS[settings.accent]);
  root.style.setProperty('--dn', String(DENSITIES[settings.density]));
  root.style.setProperty('--read-face', FACES[settings.face]);
  root.style.setProperty('--read-scale', String(SIZES[settings.size]));
  root.style.setProperty('--read-lead', String(SPACINGS[settings.spacing]));
  root.style.setProperty('--read-width', WIDTHS[settings.width]);
}

const own = <T extends object>(table: T, key: unknown, fallback: keyof T): keyof T =>
  typeof key === 'string' && Object.hasOwn(table, key) ? (key as keyof T) : fallback;

/** Reads settings saved by an earlier visit. Anything missing or unrecognised falls back to the default. */
export function parseTheme(raw: string | null): ThemeSettings {
  let saved: unknown;
  try {
    saved = JSON.parse(raw ?? 'null');
  } catch {
    saved = null;
  }
  const v = (typeof saved === 'object' && saved !== null ? saved : {}) as Record<string, unknown>;
  return {
    theme: own(THEMES, v.theme, DEFAULT_THEME.theme),
    accent: own(ACCENTS, v.accent, DEFAULT_THEME.accent),
    density: own(DENSITIES, v.density, DEFAULT_THEME.density),
    shortcuts: own(SHORTCUTS, v.shortcuts, DEFAULT_THEME.shortcuts),
    face: own(FACES, v.face, DEFAULT_THEME.face),
    size: own(SIZES, v.size, DEFAULT_THEME.size),
    spacing: own(SPACINGS, v.spacing, DEFAULT_THEME.spacing),
    width: own(WIDTHS, v.width, DEFAULT_THEME.width),
  };
}
