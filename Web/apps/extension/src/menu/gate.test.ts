import { describe, expect, it } from "vitest";
import { pointerPickAllowed, VisibilityGate } from "./gate";

describe("VisibilityGate", () => {
  it("opens after 400 ms of continuous visibility", () => {
    const gate = new VisibilityGate();
    expect(gate.ready(1_000)).toBe(false);
    gate.visible(1_000);
    expect(gate.ready(1_399)).toBe(false);
    expect(gate.ready(1_400)).toBe(true);
  });

  it("restarts when the menu is covered", () => {
    const gate = new VisibilityGate();
    gate.visible(0);
    gate.hidden();
    expect(gate.ready(1_000)).toBe(false);
    gate.visible(1_000);
    gate.visible(1_300);
    expect(gate.ready(1_399)).toBe(false);
    expect(gate.ready(1_400)).toBe(true);
  });

  it("restarts when the menu moves, without making a hidden menu visible", () => {
    const gate = new VisibilityGate();
    gate.visible(0);
    gate.moved(500);
    expect(gate.ready(899)).toBe(false);
    expect(gate.ready(900)).toBe(true);
    gate.hidden();
    gate.moved(1_000);
    expect(gate.ready(2_000)).toBe(false);
  });
});

describe("pointerPickAllowed", () => {
  const at = { x: 300, y: 500 };
  const pick = (over: Partial<Parameters<typeof pointerPickAllowed>[0]>) =>
    pointerPickAllowed({ offset: at, recorded: at, since: 0, now: 400, gateReady: true, ...over });

  it("allows a click when the menu held its screen position for 400 ms", () => {
    expect(pick({})).toBe(true);
    expect(pick({ now: 399 })).toBe(false);
  });

  it("refuses when the menu moved under the click", () => {
    expect(pick({ offset: { x: 300, y: 540 } })).toBe(false);
  });

  it("refuses without an earlier pointer event inside the menu", () => {
    expect(pick({ recorded: undefined, since: undefined })).toBe(false);
  });

  it("allows once a changed position has been stable for 400 ms", () => {
    const moved = { x: 300, y: 540 };
    expect(pick({ offset: moved, recorded: moved, since: 1_000, now: 1_200 })).toBe(false);
    expect(pick({ offset: moved, recorded: moved, since: 1_000, now: 1_400 })).toBe(true);
  });

  it("still needs the visibility gate", () => {
    expect(pick({ gateReady: false })).toBe(false);
  });
});
