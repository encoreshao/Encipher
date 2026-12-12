const MIN_VISIBLE_MS = 400;

/** A pick counts only after the menu has been seen, unobscured, long enough to be a deliberate choice. */
export class VisibilityGate {
  private since: number | undefined;

  visible(now: number): void {
    this.since ??= now;
  }

  moved(now: number): void {
    if (this.since !== undefined) this.since = now;
  }

  hidden(): void {
    this.since = undefined;
  }

  ready(now: number): boolean {
    return this.since !== undefined && now - this.since >= MIN_VISIBLE_MS;
  }
}

export interface Offset {
  x: number;
  y: number;
}

/** Read inside the menu frame, which the page can't stall, so a move the page hid from the content script still counts. */
export function pointerPickAllowed(p: { offset: Offset; recorded?: Offset; since?: number; now: number; gateReady: boolean }): boolean {
  if (!p.gateReady || !p.recorded || p.since === undefined) return false;
  return p.offset.x === p.recorded.x && p.offset.y === p.recorded.y && p.now - p.since >= MIN_VISIBLE_MS;
}
