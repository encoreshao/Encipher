import { describe, expect, it } from "vitest";
import { VisibilityGate } from "./gate";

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
