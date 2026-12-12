import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import type { BridgeClient } from "../bridge/client";
import type { BridgeRequest, BridgeResponse } from "../bridge/protocol";
import { route } from "./inline";
import { PendingSaves, saving } from "./saving";

const id = "abcdefghijklmnop";
const base = `chrome-extension://${id}/`;
const tab = { id: 7 } as chrome.tabs.Tab;
const top = { tabId: 7, frameId: 0, documentId: "login-doc", origin: "https://example.com" };
const creds = { username: "alice", password: "hunter2" };

describe("PendingSaves", () => {
  it("holds a capture for two minutes", () => {
    const saves = new PendingSaves();
    saves.hold(top, creds, 0);
    expect(saves.peek(7, 120_000)).toMatchObject(creds);
    expect(saves.take(7, 120_001)).toBeUndefined();
    expect(saves.peek(7, 1)).toBeUndefined();
  });

  it("is used up by take and forgets dropped tabs", () => {
    const saves = new PendingSaves();
    saves.hold(top, creds, 0);
    expect(saves.take(7, 1)).toMatchObject({ ...creds, frame: top });
    expect(saves.take(7, 2)).toBeUndefined();
    saves.hold(top, creds, 0);
    saves.drop(7);
    expect(saves.peek(7, 1)).toBeUndefined();
  });

  it("shows on a new top-frame document, not the one that captured or a subframe", () => {
    const saves = new PendingSaves();
    expect(saves.shouldShow({ ...top, documentId: "next" }, "pageReady", 1)).toBe(false);
    saves.hold(top, creds, 0);
    expect(saves.shouldShow(top, "pageReady", 1)).toBe(false);
    expect(saves.shouldShow({ ...top, frameId: 2, documentId: "ad" }, "pageReady", 1)).toBe(false);
    expect(saves.shouldShow({ ...top, documentId: "next" }, "pageReady", 1)).toBe(true);
    expect(saves.shouldShow({ ...top, documentId: "next" }, "pageReady", 120_001)).toBe(false);
  });

  it("shows when the capturing frame's password field goes away, and only for that frame", () => {
    const saves = new PendingSaves();
    expect(saves.shouldShow(top, "loginGone", 1)).toBe(false);
    saves.hold(top, creds, 0);
    expect(saves.shouldShow({ ...top, frameId: 3, documentId: "other" }, "loginGone", 1)).toBe(false);
    expect(saves.shouldShow(top, "loginGone", 1)).toBe(true);
  });
});

describe("route for saving", () => {
  const content = { id, tab, frameId: 3, documentId: "doc", origin: "https://login.example.net", url: "https://login.example.net/x" };
  const bar = { id, tab, frameId: 5, url: `${base}savebar.html#token` };
  const at = (sender: chrome.runtime.MessageSender, message: unknown) => route(message, sender, id, base);

  it("attributes a capture to the sending frame's origin, whatever the body says", () => {
    expect(at(content, { kind: "captured", username: "a", password: "p", origin: "https://bank.example" })).toEqual({
      from: "content",
      frame: { tabId: 7, frameId: 3, documentId: "doc", origin: "https://login.example.net" },
      message: { kind: "captured", username: "a", password: "p" },
    });
    expect(at(content, { kind: "captured", username: "a", password: "" })).toBeNull();
    expect(at(content, { kind: "captured", password: "p" })).toBeNull();
  });

  it("accepts pageReady only from the top frame", () => {
    expect(at(content, { kind: "pageReady" })).toBeNull();
    expect(at({ ...content, frameId: 0 }, { kind: "pageReady" })).toMatchObject({ from: "content", message: { kind: "pageReady" } });
    expect(at(content, { kind: "loginGone" })).toMatchObject({ from: "content", message: { kind: "loginGone" } });
  });

  it("accepts bar messages only from the extension's save bar page in a tab", () => {
    expect(at(bar, { kind: "barSave", token: "t", vaultID: "v" })).toEqual({ from: "savebar", tabId: 7, message: { kind: "barSave", token: "t", vaultID: "v" } });
    expect(at(bar, { kind: "barNever", token: "t" })).toEqual({ from: "savebar", tabId: 7, message: { kind: "barNever", token: "t" } });
    expect(at(bar, { kind: "barSave", token: "t", vaultID: 4 })).toBeNull();
    expect(at({ ...bar, tab: undefined }, { kind: "barState", token: "t" })).toBeNull();
    expect(at(bar, { kind: "menuPick", token: "t", itemID: "x" })).toBeNull();
    expect(at({ ...bar, url: `${base}menu.html#t` }, { kind: "barSave", token: "t" })).toBeNull();
    expect(at(content, { kind: "barSave", token: "t" })).toBeNull();
    expect(at({ ...content, url: "https://evil.example/savebar.html#t", origin: "https://evil.example" }, { kind: "barUpdate", token: "t" })).toBeNull();
  });
});

describe("saving", () => {
  const sendMessage = vi.fn(async () => undefined);
  beforeEach(() => {
    vi.useFakeTimers();
    sendMessage.mockClear();
    vi.stubGlobal("chrome", { tabs: { sendMessage } });
  });
  afterEach(() => {
    vi.useRealTimers();
    vi.unstubAllGlobals();
  });

  const setup = (answers: Partial<Record<BridgeRequest["type"], Partial<BridgeResponse>>>, state = "ready") => {
    const request = vi.fn(async (r: BridgeRequest): Promise<BridgeResponse> => ({ id: 1, ok: true, ...answers[r.type] }));
    const saves = saving({ state: async () => ({ kind: state }), request } as unknown as BridgeClient);
    const content = (message: { kind: "captured"; username: string; password: string } | { kind: "pageReady" } | { kind: "loginGone" }, frame = top) =>
      saves.handle({ from: "content", frame, message });
    const bar = (message: Parameters<typeof saves.handle>[0] extends infer R ? (R extends { from: "savebar"; message: infer M } ? M : never) : never) =>
      saves.handle({ from: "savebar", tabId: 7, message });
    const shownToken = () => (sendMessage.mock.calls.at(-1) as unknown as [number, { kind: string; token: string }, object])?.[1].token;
    return { request, saves, content, bar, shownToken };
  };
  const capturedThenNavigated = async (s: ReturnType<typeof setup>) => {
    await s.content({ kind: "captured", ...creds });
    await s.content({ kind: "pageReady" }, { ...top, documentId: "next" });
  };

  it("asks the app with the capturing frame's origin and shows the bar in the new top document", async () => {
    const s = setup({ saveCheck: { action: "save" } });
    await capturedThenNavigated(s);
    expect(s.request).toHaveBeenCalledWith({ type: "saveCheck", origin: "https://example.com", ...creds });
    expect(sendMessage).toHaveBeenCalledWith(7, { kind: "showSaveBar", token: expect.any(String) }, { documentId: "next" });
  });

  it("shows nothing and forgets the capture when the login is already saved", async () => {
    const s = setup({ saveCheck: { action: "none" } });
    await capturedThenNavigated(s);
    expect(sendMessage).not.toHaveBeenCalled();
    await s.content({ kind: "pageReady" }, { ...top, documentId: "third" });
    expect(s.request).toHaveBeenCalledTimes(1);
  });

  it("shows nothing for an older app, or one that isn't paired", async () => {
    const old = setup({ saveCheck: { ok: false, error: "unsupported" } });
    await capturedThenNavigated(old);
    const unpaired = setup({}, "unpaired");
    await capturedThenNavigated(unpaired);
    expect(unpaired.request).not.toHaveBeenCalled();
    expect(sendMessage).not.toHaveBeenCalled();
  });

  it("offers to unlock a locked vault, then shows the save after unlocking", async () => {
    const answers: Parameters<typeof setup>[0] = { saveCheck: { ok: false, error: "locked" } };
    const s = setup(answers);
    await capturedThenNavigated(s);
    const token = s.shownToken();
    expect(await s.bar({ kind: "barState", token })).toMatchObject({ locked: true, host: "example.com" });
    await s.bar({ kind: "barUnlock", token });
    expect(s.request).toHaveBeenCalledWith({ type: "unlock" });
    answers.saveCheck = { action: "save" };
    answers.vaults = { vaults: [{ vaultID: "w", name: "Work", colorIndex: 1, isCurrent: false }, { vaultID: "p", name: "Personal", colorIndex: 0, isCurrent: true }] };
    expect(await s.bar({ kind: "barState", token })).toEqual({
      locked: false,
      action: "save",
      host: "example.com",
      username: "alice",
      vaults: [{ vaultID: "p", name: "Personal", colorIndex: 0, isCurrent: true }, { vaultID: "w", name: "Work", colorIndex: 1, isCurrent: false }],
    });
  });

  it("saves the held values into the chosen vault and forgets them", async () => {
    const s = setup({ saveCheck: { action: "save" }, save: { itemID: "new" } });
    await capturedThenNavigated(s);
    const token = s.shownToken();
    expect(await s.bar({ kind: "barSave", token, vaultID: "w" })).toEqual({ ok: true });
    expect(s.request).toHaveBeenCalledWith({ type: "save", origin: "https://example.com", ...creds, vaultID: "w" });
    expect(await s.bar({ kind: "barSave", token })).toEqual({ ok: false, error: "expired" });
    expect(s.request).toHaveBeenCalledTimes(2);
  });

  it("updates only the item the app named for this origin", async () => {
    const s = setup({ saveCheck: { action: "update", itemID: "item-1" } });
    await capturedThenNavigated(s);
    const token = s.shownToken();
    expect(await s.bar({ kind: "barState", token })).toMatchObject({ action: "update", username: "alice" });
    expect(await s.bar({ kind: "barUpdate", token })).toEqual({ ok: true });
    expect(s.request).toHaveBeenCalledWith({ type: "update", itemID: "item-1", origin: "https://example.com", password: "hunter2" });
  });

  it("saves a subframe capture for the subframe's origin, shown on a loginGone from it", async () => {
    const s = setup({ saveCheck: { action: "save" }, save: { itemID: "new" } });
    const frame = { tabId: 7, frameId: 4, documentId: "sso", origin: "https://sso.example.org" };
    await s.content({ kind: "captured", ...creds }, frame);
    await s.content({ kind: "loginGone" }, frame);
    expect(sendMessage).toHaveBeenCalledWith(7, { kind: "showSaveBar", token: expect.any(String) }, { frameId: 0 });
    expect(await s.bar({ kind: "barState", token: s.shownToken() })).toMatchObject({ host: "sso.example.org" });
    await s.bar({ kind: "barSave", token: s.shownToken() });
    expect(s.request).toHaveBeenCalledWith({ type: "save", origin: "https://sso.example.org", ...creds, vaultID: undefined });
  });

  it("rejects a stale or foreign token and does nothing", async () => {
    const s = setup({ saveCheck: { action: "save" } });
    await capturedThenNavigated(s);
    const token = s.shownToken();
    expect(await s.bar({ kind: "barSave", token: "guess" })).toEqual({ ok: false, error: "expired" });
    expect(await s.saves.handle({ from: "savebar", tabId: 8, message: { kind: "barSave", token } })).toEqual({ ok: false, error: "expired" });
    vi.setSystemTime(Date.now() + 120_001);
    expect(await s.bar({ kind: "barSave", token })).toEqual({ ok: false, error: "expired" });
    expect(s.request.mock.calls.map(([r]) => r.type)).toEqual(["saveCheck"]);
  });

  it("Not now and Never forget the capture; Never also tells the app", async () => {
    const s = setup({ saveCheck: { action: "save" } });
    await capturedThenNavigated(s);
    expect(await s.bar({ kind: "barNotNow", token: s.shownToken() })).toEqual({ ok: true });
    expect(s.saves.pending.peek(7, Date.now())).toBeUndefined();
    await capturedThenNavigated(s);
    expect(await s.bar({ kind: "barNever", token: s.shownToken() })).toEqual({ ok: true });
    expect(s.request).toHaveBeenCalledWith({ type: "neverSave", origin: "https://example.com" });
    expect(s.saves.pending.peek(7, Date.now())).toBeUndefined();
  });

  it("forgets a closed tab", async () => {
    const s = setup({ saveCheck: { action: "save" } });
    await capturedThenNavigated(s);
    const token = s.shownToken();
    s.saves.dropTab(7);
    expect(await s.bar({ kind: "barState", token })).toEqual({ expired: true });
  });
});
