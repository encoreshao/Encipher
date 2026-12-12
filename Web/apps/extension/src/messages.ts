import type { BridgeItem, BridgeRequest, Field } from "./bridge/protocol";
import type { FieldKind } from "./content/detect";

export type PopupMessage =
  | { kind: "state" }
  | { kind: "pair" }
  | { kind: "request"; request: BridgeRequest }
  | { kind: "fill"; itemID: string; tabID: number }
  | { kind: "openWelcome" }
  | { kind: "refreshToolbar" };

export type ContentMessage = { kind: "openMenu"; fieldKind: FieldKind };

export type MenuMessage =
  | { kind: "menuItems"; token: string }
  | { kind: "menuPick"; token: string; itemID: string }
  | { kind: "menuUnlock"; token: string }
  | { kind: "menuClose"; token: string }
  | { kind: "menuResize"; token: string; height: number }
  | { kind: "menuSetUp"; token: string };

export type MenuState =
  | { state: "ready"; host: string; fieldKind: FieldKind; items: BridgeItem[]; recent?: string }
  | { state: "locked" | "notPaired" | "unavailable" | "expired" };

export type PickResult = { ok: true } | { ok: false; error: "locked" | "declined" | "expired" | "busy" | "unavailable" };

export type ToContent =
  | { kind: "fill"; values: Partial<Record<Field, string>>; origin: string }
  | { kind: "closeMenu" }
  | { kind: "resizeMenu"; height: number }
  | { kind: "openMenuAtFocus" };
