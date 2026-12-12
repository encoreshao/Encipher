import { beforeEach, describe, expect, it, vi } from "vitest";
import type { BridgeClient } from "../bridge/client";
import type { BridgeRequest, BridgeResponse } from "../bridge/protocol";
import { inlineMenu } from "./inline";

const item = (itemID: string) => ({ itemID, vaultID: "v", vaultName: "Personal", vaultColorIndex: 0, title: itemID, username: "jane", hasTOTP: true });
const frame = { tabId: 7, frameId: 3, documentId: "doc", origin: "https://accounts.example.net" };
const sendMessage = vi.fn();

function setUp(reveal: (request: BridgeRequest) => BridgeResponse) {
  const request = vi.fn(async (r: BridgeRequest): Promise<BridgeResponse> => (r.type === "suggestions" ? { id: 1, ok: true, items: [item("a"), item("b")] } : reveal(r)));
  const client = { state: async () => ({ kind: "ready" }), request } as unknown as BridgeClient;
  const inline = inlineMenu(client, async () => undefined);
  const menu = (message: Record<string, unknown>) => inline.handle({ from: "menu", tabId: 7, message: message as never });
  const open = async () => {
    const { token } = (await inline.handle({ from: "content", frame, message: { kind: "openMenu", fieldKind: "password" } })) as { token: string };
    await menu({ kind: "menuItems", token });
    return token;
  };
  return { request, menu, open };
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
