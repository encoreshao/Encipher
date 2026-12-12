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
