export const PROTOCOL_VERSION = 1;
export const HOST_NAME = "com.ekohe.encipher";

export type Field = "username" | "password" | "totp";

export interface BridgeRequest {
  type: "status" | "unlock" | "suggestions" | "search" | "reveal" | "totp" | "copy" | "lock" | "vaults" | "saveCheck" | "save" | "update" | "generate" | "neverSave";
  origin?: string;
  query?: string;
  itemID?: string;
  fields?: Field[];
  field?: Field;
  username?: string;
  password?: string;
  vaultID?: string;
}

export interface BridgeVaultSummary {
  vaultID: string;
  name: string;
  colorIndex: number;
  isCurrent: boolean;
}

export interface BridgeItem {
  itemID: string;
  vaultID: string;
  vaultName: string;
  vaultColorIndex: number;
  title: string;
  username: string;
  url?: string;
  hasTOTP: boolean;
}

export interface BridgeResponse {
  id: number;
  ok: boolean;
  error?: "locked" | "notFound" | "declined" | "unsupported" | "badRequest" | "unavailable";
  state?: "locked" | "unlocked";
  appVersion?: string;
  items?: BridgeItem[];
  values?: Partial<Record<Field, string>>;
  secondsRemaining?: number;
  vaults?: BridgeVaultSummary[];
  action?: "save" | "update" | "none";
  itemID?: string;
  password?: string;
}

export interface ControlMessage {
  v: number;
  type: string;
  browser?: string;
  pairID?: string;
  publicKey?: string;
}

export type ConnectionState =
  | { kind: "notConnected" }
  | { kind: "appUnavailable" }
  | { kind: "unpaired" }
  | { kind: "pairing"; code: string[] }
  | { kind: "versionMismatch"; update: "app" | "extension" }
  | { kind: "ready" };
