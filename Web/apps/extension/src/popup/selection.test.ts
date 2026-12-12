import { describe, expect, it } from "vitest";
import { move } from "./selection";

describe("move", () => {
  it("returns -1 for an empty list", () => {
    expect(move(-1, 1, 0)).toBe(-1);
    expect(move(3, -1, 0)).toBe(-1);
  });
  it("enters the list from no selection", () => {
    expect(move(-1, 1, 4)).toBe(0);
    expect(move(-1, -1, 4)).toBe(3);
  });
  it("clamps to the ends", () => {
    expect(move(0, -1, 4)).toBe(0);
    expect(move(3, 1, 4)).toBe(3);
    expect(move(1, 1, 4)).toBe(2);
    expect(move(9, 1, 4)).toBe(3);
  });
});
