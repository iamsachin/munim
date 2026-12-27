import { COLOURS, type Colour } from '../ui/atoms';

const KEY = 'munim.colour';

/** The colour the next highlight is made in: the one last picked, in this browser. */
export function colourNow(): Colour {
  try {
    const kept = localStorage.getItem(KEY) ?? '';
    return Object.hasOwn(COLOURS, kept) ? (kept as Colour) : 'amber';
  } catch {
    return 'amber';
  }
}

export function keepColour(colour: Colour) {
  try {
    localStorage.setItem(KEY, colour);
  } catch {
    // The next one is amber, then.
  }
}
