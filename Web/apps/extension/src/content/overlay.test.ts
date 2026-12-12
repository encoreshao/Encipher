import { describe, expect, it } from "vitest";
import { iconPosition, menuPosition } from "./overlay";

const viewport = { width: 1000, height: 800 };
const rect = (left: number, top: number, width: number, height: number) => ({ left, top, width, height });

describe("iconPosition", () => {
  it("sits inside the field's right edge, vertically centred", () => {
    expect(iconPosition(rect(100, 200, 240, 36), viewport)).toEqual({ left: 312, top: 210 });
  });

  it("is hidden for empty rects", () => {
    expect(iconPosition(rect(100, 200, 0, 0), viewport)).toBeNull();
  });

  it("is hidden when the field is off-screen", () => {
    expect(iconPosition(rect(100, -50, 240, 36), viewport)).toBeNull();
    expect(iconPosition(rect(100, 800, 240, 36), viewport)).toBeNull();
    expect(iconPosition(rect(-300, 200, 240, 36), viewport)).toBeNull();
    expect(iconPosition(rect(1000, 200, 240, 36), viewport)).toBeNull();
  });

  it("is hidden in fields too small to hold it, like one-digit code boxes", () => {
    expect(iconPosition(rect(100, 200, 40, 40), viewport)).toBeNull();
    expect(iconPosition(rect(100, 200, 240, 14), viewport)).toBeNull();
  });
});

describe("menuPosition", () => {
  const size = { width: 280, height: 200 };
  it("opens under the field, aligned to its left edge", () => {
    expect(menuPosition(rect(100, 200, 240, 36), viewport, size)).toEqual({ left: 100, top: 240 });
  });

  it("opens above when there is no room below", () => {
    expect(menuPosition(rect(100, 700, 240, 36), viewport, size)).toEqual({ left: 100, top: 496 });
  });

  it("stays inside the viewport horizontally", () => {
    expect(menuPosition(rect(900, 200, 90, 36), viewport, size).left).toBe(716);
    expect(menuPosition(rect(-20, 200, 90, 36), viewport, size).left).toBe(4);
  });
});
