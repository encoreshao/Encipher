import type { BridgeItem, BridgeRequest, BridgeVaultSummary, Field } from "./bridge/protocol";
import type { FieldKind } from "./content/detect";

export type PopupMessage =
  | { kind: "state" }
  | { kind: "pair" }
  | { kind: "request"; request: BridgeRequest }
  | { kind: "fill"; itemID: string; tabID: number }
  | { kind: "openWelcome" }
  | { kind: "refreshToolbar" };

export type SaveContentMessage =
  | { kind: "captured"; username: string; password: string }
  | { kind: "typedUsername"; value: string }
  | { kind: "loginGone" }
  | { kind: "pageReady"; showsPassword: boolean };

export type ContentMessage = { kind: "openMenu"; fieldKind: FieldKind } | SaveContentMessage;

export type MenuMessage =
  | { kind: "menuItems"; token: string }
  | { kind: "menuPick"; token: string; itemID: string }
  | { kind: "menuSuggest"; token: string }
  | { kind: "menuUnlock"; token: string }
  | { kind: "menuClose"; token: string }
  | { kind: "menuResize"; token: string; height: number }
  | { kind: "menuSetUp"; token: string };

export type MenuState =
  | { state: "ready"; host: string; fieldKind: FieldKind; items: BridgeItem[]; recent?: string; canSuggest: boolean }
  | { state: "locked" | "notPaired" | "unavailable" | "expired" };

export type BarMessage =
  | { kind: "barState"; token: string }
  | { kind: "barSave"; token: string; vaultID?: string }
  | { kind: "barUpdate"; token: string }
  | { kind: "barNotNow"; token: string }
  | { kind: "barNever"; token: string }
  | { kind: "barUnlock"; token: string }
  | { kind: "barResize"; token: string; height: number }
  | { kind: "barClose"; token: string };

export type BarState =
  | { locked: boolean; action: "save" | "update"; host: string; username: string; vaults: BridgeVaultSummary[] }
  | { expired: true };

export type BarResult = { ok: true } | { ok: false; error: "locked" | "expired" | "busy" | "unavailable" };

export type PickResult = { ok: true } | { ok: false; error: "locked" | "declined" | "expired" | "busy" | "unavailable" | "unsupported" };

export type ToContent =
  | { kind: "fill"; values: Partial<Record<Field | "newPassword", string>>; origin: string }
  | { kind: "closeMenu" }
  | { kind: "resizeMenu"; height: number }
  | { kind: "openMenuAtFocus" }
  | { kind: "showSaveBar"; token: string }
  | { kind: "resizeSaveBar"; height: number }
  | { kind: "closeSaveBar" };
