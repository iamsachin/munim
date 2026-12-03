export interface Fold {
  /** Not drawn at all: it is under a folded reply. */
  hidden: boolean;
  /** Drawn as one line: its own text and the replies under it are hidden. */
  folded: boolean;
  /** For a folded reply, how many it hides: itself and those under it. */
  hides: number;
}

/**
 * How each reply of a thread is drawn, given which the owner folded. `open` are replies that
 * must be seen (a search matched in them, or a citation points there): they and the replies
 * above them are drawn open whatever was folded, without changing what is remembered.
 */
export function foldsOf(
  replies: readonly { depth: number; folded: boolean }[],
  open: ReadonlySet<number> = new Set(),
): Fold[] {
  const kept = new Set<number>();
  for (const n of open) {
    let depth = replies[n]?.depth ?? 0;
    kept.add(n);
    for (let up = n - 1; up >= 0 && depth > 0; up--) {
      const above = replies[up]?.depth ?? 0;
      if (above < depth) {
        kept.add(up);
        depth = above;
      }
    }
  }

  const folds: Fold[] = [];
  // The folded reply now hiding those after it, until one at its depth or above comes.
  let head: Fold | undefined;
  let under = 0;
  replies.forEach((reply, n) => {
    if (head && reply.depth > under) {
      head.hides++;
      folds.push({ hidden: true, folded: false, hides: 0 });
      return;
    }
    const folded = reply.folded && !kept.has(n);
    const fold = { hidden: false, folded, hides: folded ? 1 : 0 };
    folds.push(fold);
    head = folded ? fold : undefined;
    under = reply.depth;
  });
  return folds;
}
