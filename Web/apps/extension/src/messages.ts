import type { BridgeRequest } from "./bridge/protocol";

export type PopupMessage =
  | { kind: "state" }
  | { kind: "pair" }
  | { kind: "request"; request: BridgeRequest }
  | { kind: "fill"; itemID: string; tabID: number }
  | { kind: "openWelcome" }
  | { kind: "refreshToolbar" };
