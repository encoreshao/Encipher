import { describe, expect, it } from "vitest";
import { VAULT_COLORS, vaultColor } from "./palette";

describe("vaultColor", () => {
  it("matches the app palette and wraps out-of-range indexes", () => {
    expect(VAULT_COLORS).toEqual(["#0070E3", "#5957D6", "#A647D6", "#E0245E", "#D93026", "#D66B00", "#1A8FA6", "#248A3D", "#1C1C1F"]);
    expect(vaultColor(0)).toBe("#0070E3");
    expect(vaultColor(8)).toBe("#1C1C1F");
    expect(vaultColor(9)).toBe("#0070E3");
    expect(vaultColor(-1)).toBe("#1C1C1F");
  });
});
