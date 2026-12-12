import type { BridgeItem } from "../bridge/protocol";

export function bestMatch(items: BridgeItem[]): BridgeItem | undefined {
  return items[0];
}
