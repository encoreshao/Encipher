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

export interface PointerSample {
  screenX: number;
  screenY: number;
  clientX: number;
  clientY: number;
}

/** Page zoom seen from inside the frame: screen coordinates are DIPs, client coordinates CSS px. */
export class Zoom {
  k = 1;
  private screen = 0;
  private client = 0;
  private anchor: PointerSample | undefined;

  observe(p: PointerSample): void {
    const a = (this.anchor ??= p);
    let used = false;
    for (const [ds, dc] of [[p.screenX - a.screenX, p.clientX - a.clientX], [p.screenY - a.screenY, p.clientY - a.clientY]]) {
      if (Math.abs(dc) < 4) continue;
      used = true;
      const ratio = ds / dc;
      if (ratio < 0.25 || ratio > 5) continue;
      // Summing distances before dividing keeps whole-DIP rounding from piling up.
      this.screen += Math.abs(ds);
      this.client += Math.abs(dc);
    }
    if (!used) return;
    this.anchor = p;
    if (this.client > 4_000) [this.screen, this.client] = [this.screen / 2, this.client / 2];
    if (this.client) this.k = this.screen / this.client;
  }
}

export const offsetAt = (p: PointerSample, k: number): Offset => ({ x: p.screenX - p.clientX * k, y: p.screenY - p.clientY * k });

export const sameOffset = (a: Offset, b: Offset): boolean => Math.abs(a.x - b.x) <= 2 && Math.abs(a.y - b.y) <= 2;

/** Read inside the menu frame, which the page can't stall, so a move the page hid from the content script still counts. */
export function pointerPickAllowed(p: { offset: Offset; recorded?: Offset; since?: number; now: number; gateReady: boolean }): boolean {
  if (!p.gateReady || !p.recorded || p.since === undefined) return false;
  return sameOffset(p.offset, p.recorded) && p.now - p.since >= MIN_VISIBLE_MS;
}

/** A page can focus the menu while the user types, so Return fills only after an arrow key chose a row inside the menu. */
export const keyPickAllowed = (p: { arrowed: boolean; gateReady: boolean }): boolean => p.arrowed && p.gateReady;
