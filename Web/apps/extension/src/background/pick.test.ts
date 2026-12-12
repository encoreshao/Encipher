import { beforeEach, describe, expect, it, vi } from "vitest";
import type { BridgeClient } from "../bridge/client";
import type { BridgeRequest, BridgeResponse } from "../bridge/protocol";
import type { FieldKind } from "../content/detect";
import { inlineMenu } from "./inline";

const item = (itemID: string) => ({ itemID, vaultID: "v", vaultName: "Personal", vaultColorIndex: 0, title: itemID, username: "jane", hasTOTP: true });
const frame = { tabId: 7, frameId: 3, documentId: "doc", origin: "https://accounts.example.net" };
const sendMessage = vi.fn();

function setUp(reveal: (request: BridgeRequest) => BridgeResponse) {
  const request = vi.fn(async (r: BridgeRequest): Promise<BridgeResponse> => (r.type === "suggestions" ? { id: 1, ok: true, items: [item("a"), item("b")] } : reveal(r)));
  const client = { state: async () => ({ kind: "ready" }), request } as unknown as BridgeClient;
  const filledUsername = vi.fn();
  const inline = inlineMenu(client, async () => undefined, filledUsername);
  const menu = (message: Record<string, unknown>) => inline.handle({ from: "menu", tabId: 7, message: message as never });
  let state: unknown;
  const open = async (fieldKind: FieldKind = "password") => {
    const { token } = (await inline.handle({ from: "content", frame, message: { kind: "openMenu", fieldKind } })) as { token: string };
    state = await menu({ kind: "menuItems", token });
    return token;
  };
  return { inline, request, menu, open, filledUsername, state: () => state };
}

describe("menu pick", () => {
  beforeEach(() => {
    sendMessage.mockReset().mockResolvedValue(undefined);
    vi.stubGlobal("chrome", { tabs: { sendMessage } });
  });

  it("reveals with the session's origin and fills only the asking document", async () => {
    const { request, menu, open } = setUp(() => ({ id: 2, ok: true, values: { username: "jane", password: "pw" } }));
    const token = await open();
    expect(await menu({ kind: "menuPick", token, itemID: "b" })).toEqual({ ok: true });
    expect(request).toHaveBeenLastCalledWith({ type: "reveal", itemID: "b", origin: "https://accounts.example.net", fields: ["username", "password"] });
    expect(sendMessage).toHaveBeenCalledWith(7, { kind: "fill", values: { username: "jane", password: "pw" }, origin: "https://accounts.example.net" }, { documentId: "doc" });
    expect(await menu({ kind: "menuItems", token })).toEqual({ state: "expired" });
  });

  it("remembers the username it filled as the tab's recent username for that origin", async () => {
    const { menu, open, filledUsername } = setUp(() => ({ id: 2, ok: true, values: { username: "jane", password: "pw" } }));
    const token = await open();
    await menu({ kind: "menuPick", token, itemID: "a" });
    expect(filledUsername).toHaveBeenCalledWith(expect.objectContaining(frame), "jane");
  });

  it("rejects an item the session did not offer", async () => {
    const { request, menu, open } = setUp(() => ({ id: 2, ok: true, values: {} }));
    const token = await open();
    expect(await menu({ kind: "menuPick", token, itemID: "other" })).toEqual({ ok: false, error: "expired" });
    expect(request.mock.calls.some(([r]) => r.type === "reveal")).toBe(false);
    expect(sendMessage).not.toHaveBeenCalled();
  });

  it("keeps the token when the reveal fails", async () => {
    const { menu, open } = setUp(() => ({ id: 2, ok: false, error: "locked" }));
    const token = await open();
    expect(await menu({ kind: "menuPick", token, itemID: "a" })).toEqual({ ok: false, error: "locked" });
    expect(sendMessage).not.toHaveBeenCalled();
    expect(await menu({ kind: "menuItems", token })).toMatchObject({ state: "ready" });
  });

  it("ignores a second pick while one is in flight", async () => {
    let finish: (r: BridgeResponse) => void = () => undefined;
    const { request, menu, open } = setUp(() => ({ id: 0, ok: false }));
    const token = await open();
    request.mockImplementationOnce(() => new Promise((resolve) => (finish = resolve)));
    const first = menu({ kind: "menuPick", token, itemID: "a" });
    expect(await menu({ kind: "menuPick", token, itemID: "a" })).toEqual({ ok: false, error: "busy" });
    finish({ id: 2, ok: true, values: { password: "pw" } });
    expect(await first).toEqual({ ok: true });
    expect(sendMessage).toHaveBeenCalledTimes(1);
  });
});

describe("suggested password", () => {
  beforeEach(() => {
    sendMessage.mockReset().mockResolvedValue(undefined);
    vi.stubGlobal("chrome", { tabs: { sendMessage } });
  });

  it("is offered only in a new-password field", async () => {
    const { open, state } = setUp(() => ({ id: 2, ok: true }));
    await open("newPassword");
    expect(state()).toMatchObject({ state: "ready", canSuggest: true });
    await open("password");
    expect(state()).toMatchObject({ state: "ready", canSuggest: false });
  });

  it("generates for the session's origin and fills only the asking document, once", async () => {
    const { request, menu, open } = setUp(() => ({ id: 2, ok: true, password: "Gen3rated!" }));
    const token = await open("newPassword");
    expect(await menu({ kind: "menuSuggest", token })).toEqual({ ok: true });
    expect(request).toHaveBeenLastCalledWith({ type: "generate", origin: "https://accounts.example.net" });
    expect(sendMessage).toHaveBeenCalledWith(7, { kind: "fill", values: { newPassword: "Gen3rated!" }, origin: "https://accounts.example.net" }, { documentId: "doc" });
    expect(await menu({ kind: "menuSuggest", token })).toEqual({ ok: false, error: "expired" });
    expect(request.mock.calls.filter(([r]) => r.type === "generate")).toHaveLength(1);
  });

  it("refuses a stale token, another tab, or a field that isn't a new password", async () => {
    const { inline, request, menu, open } = setUp(() => ({ id: 2, ok: true, password: "Gen3rated!" }));
    expect(await menu({ kind: "menuSuggest", token: "guess" })).toEqual({ ok: false, error: "expired" });
    const token = await open("newPassword");
    expect(await inline.handle({ from: "menu", tabId: 8, message: { kind: "menuSuggest", token } })).toEqual({ ok: false, error: "expired" });
    const signIn = await open("password");
    expect(await menu({ kind: "menuSuggest", token: signIn })).toEqual({ ok: false, error: "expired" });
    expect(request.mock.calls.some(([r]) => r.type === "generate")).toBe(false);
    expect(sendMessage).not.toHaveBeenCalled();
  });

  it("hides the row from then on when the app is too old to generate", async () => {
    const { menu, open, state } = setUp(() => ({ id: 2, ok: false, error: "unsupported" }));
    const token = await open("newPassword");
    expect(await menu({ kind: "menuSuggest", token })).toEqual({ ok: false, error: "unsupported" });
    expect(sendMessage).not.toHaveBeenCalled();
    await open("newPassword");
    expect(state()).toMatchObject({ state: "ready", canSuggest: false });
  });

  it("keeps the token when the vault is locked", async () => {
    const { menu, open } = setUp(() => ({ id: 2, ok: false, error: "locked" }));
    const token = await open("newPassword");
    expect(await menu({ kind: "menuSuggest", token })).toEqual({ ok: false, error: "locked" });
    expect(await menu({ kind: "menuItems", token })).toMatchObject({ state: "ready" });
  });
});
