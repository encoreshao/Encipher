import { describe, expect, it } from "vitest";
import type { BridgeItem } from "../bridge/protocol";
import { bestMatch } from "./bestMatch";

const item = (itemID: string): BridgeItem => ({ itemID, vaultID: "v", vaultName: "V", vaultColorIndex: 0, title: itemID, username: "u", hasTOTP: false });

describe("bestMatch", () => {
  it("returns undefined for no items", () => expect(bestMatch([])).toBeUndefined());
  it("returns the first item", () => expect(bestMatch([item("a"), item("b")])?.itemID).toBe("a"));
});
