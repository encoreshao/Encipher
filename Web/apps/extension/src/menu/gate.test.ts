import { describe, expect, it } from "vitest";
import { keyPickAllowed, offsetAt, pointerPickAllowed, sameOffset, VisibilityGate, Zoom } from "./gate";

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

  it("tolerates up to 2 px of rounding", () => {
    expect(pick({ offset: { x: 302, y: 498 } })).toBe(true);
    expect(pick({ offset: { x: 303, y: 500 } })).toBe(false);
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

describe("Zoom", () => {
  // Chrome reports screen coordinates in whole DIPs and client coordinates in CSS px, so screen = frame + client × zoom.
  const stream = (k: number, frame: { x: number; y: number }, count: number, seed = 1) => {
    let state = seed;
    const random = () => ((state = (state * 16807) % 2147483647) / 2147483647);
    return Array.from({ length: count }, () => {
      const clientX = random() * 300;
      const clientY = random() * 200;
      return { clientX, clientY, screenX: Math.round(frame.x + clientX * k), screenY: Math.round(frame.y + clientY * k) };
    });
  };

  it("starts at 1", () => {
    expect(new Zoom().k).toBe(1);
  });

  for (const k of [0.9, 1.1, 1.25]) {
    it(`keeps the offset stable while the pointer moves at zoom ${k}`, () => {
      const zoom = new Zoom();
      const frame = { x: 400, y: 300 };
      const events = stream(k, frame, 60);
      for (const event of events.slice(0, 10)) zoom.observe(event);
      const recorded = offsetAt(events[9], zoom.k);
      for (const event of events.slice(10)) {
        zoom.observe(event);
        expect(sameOffset(offsetAt(event, zoom.k), recorded)).toBe(true);
      }
    });

    it(`detects a 20 px move at zoom ${k}`, () => {
      const zoom = new Zoom();
      const events = stream(k, { x: 400, y: 300 }, 20);
      for (const event of events) zoom.observe(event);
      const recorded = offsetAt(events[19], zoom.k);
      const [moved] = stream(k, { x: 400, y: 320 }, 1, 7);
      expect(sameOffset(offsetAt(moved, zoom.k), recorded)).toBe(false);
    });
  }
});

describe("keyPickAllowed", () => {
  it("picks on Return only after an arrow key and once the menu has been visible long enough", () => {
    expect(keyPickAllowed({ arrowed: true, gateReady: true })).toBe(true);
    expect(keyPickAllowed({ arrowed: false, gateReady: true })).toBe(false);
    expect(keyPickAllowed({ arrowed: true, gateReady: false })).toBe(false);
    expect(keyPickAllowed({ arrowed: false, gateReady: false })).toBe(false);
  });
});
