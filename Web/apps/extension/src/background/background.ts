import { BridgeClient } from "../bridge/client";
import type { BridgeResponse } from "../bridge/protocol";
import { fillFields } from "../content/fill";
import type { PopupMessage, ToContent } from "../messages";
import { inlineMenu, route, type Routed } from "./inline";
import { saving } from "./saving";

const client = new BridgeClient();
const saves = saving(client);
const inline = inlineMenu(client, openWelcome, (frame, username) => saves.pending.typed(frame, username, Date.now()));

chrome.runtime.onMessage.addListener((message: unknown, sender, sendResponse) => {
  const routed = route(message, sender, chrome.runtime.id, chrome.runtime.getURL(""));
  if (!routed) return false;
  const reply = routed.from === "page" ? handle(message as PopupMessage) : dispatch(routed);
  reply.then(sendResponse, (error: unknown) => sendResponse({ id: 0, ok: false, error: "unavailable", detail: String(error) }));
  return true;
});

function dispatch(routed: Exclude<Routed, { from: "page" }>): Promise<unknown> {
  if (routed.from === "menu") return inline.handle(routed);
  if (routed.from === "savebar") return saves.handle(routed);
  const { frame, message } = routed;
  return message.kind === "openMenu" ? inline.handle({ from: "content", frame, message }) : saves.handle({ from: "content", frame, message });
}

async function handle(message: PopupMessage): Promise<unknown> {
  switch (message.kind) {
    case "state":
      return client.state();
    case "pair":
      return client.pair();
    case "request":
      return client.request(message.request);
    case "fill":
      return fill(message.itemID, message.tabID);
    case "openWelcome":
      return openWelcome();
    case "refreshToolbar":
      return refreshActiveTab();
  }
}

chrome.runtime.onInstalled.addListener(({ reason }) => {
  if (reason === "install") void openWelcome();
});

async function openWelcome(): Promise<void> {
  const url = chrome.runtime.getURL("welcome.html");
  const [existing] = await chrome.tabs.query({ url });
  if (existing?.id === undefined) {
    await chrome.tabs.create({ url });
    return;
  }
  await chrome.tabs.update(existing.id, { active: true });
  await chrome.windows.update(existing.windowId, { focused: true });
}

const isWebURL = (url?: string): url is string => /^https?:\/\//.test(url ?? "");
const openPopup = () => chrome.action.openPopup().catch(() => undefined);

chrome.commands.onCommand.addListener(async (command) => {
  if (command !== "fill-best-match") return;
  try {
    const [tab] = await chrome.tabs.query({ active: true, currentWindow: true });
    if (tab?.id === undefined || !isWebURL(tab.url)) return void openPopup();
    const suggestions = await client.request({ type: "suggestions", origin: tab.url });
    const items = suggestions.ok ? (suggestions.items ?? []) : [];
    if (items.length === 1) {
      const result = await fill(items[0].itemID, tab.id);
      if (!result.ok) void openPopup();
      return;
    }
    const opened = items.length > 1 && (await chrome.tabs.sendMessage(tab.id, { kind: "openMenuAtFocus" } satisfies ToContent, { frameId: 0 }).catch(() => false));
    if (opened !== true) void openPopup();
  } catch {
    void openPopup();
  }
});

const generations = new Map<number, number>();
const inFlight = new Set<number>();
const rerun = new Set<number>();
let iconGeneration = 0;

const setIcon = (colour: boolean) =>
  chrome.action.setIcon({ path: colour ? { 16: "icons/icon-16.png", 32: "icons/icon-32.png" } : { 16: "icons/icon-gray-16.png", 32: "icons/icon-gray-32.png" } });

async function paintToolbar(tabId: number, url: string | undefined, generation: number): Promise<void> {
  if (!isWebURL(url)) return void (await chrome.action.setBadgeText({ tabId, text: "" }));
  const icon = ++iconGeneration;
  let count: number | undefined;
  if (client.isConnected) {
    const suggestions = await client.request({ type: "suggestions", origin: url }, { reuseOnly: true });
    if (suggestions.ok) count = suggestions.items?.length ?? 0;
  }
  if (generations.get(tabId) !== generation) return;
  if (icon === iconGeneration) await setIcon(count !== undefined);
  await chrome.action.setBadgeText({ tabId, text: count ? String(Math.min(count, 99)) : "" });
  await chrome.action.setBadgeBackgroundColor({ color: "#5C4AC7" });
}

async function updateTab(tabId: number, url: string | undefined): Promise<void> {
  const generation = (generations.get(tabId) ?? 0) + 1;
  generations.set(tabId, generation);
  if (inFlight.has(tabId)) {
    rerun.add(tabId);
    return;
  }
  inFlight.add(tabId);
  try {
    await paintToolbar(tabId, url, generation);
  } catch {
    // toolbar is best-effort; the next tab event repaints it
  } finally {
    inFlight.delete(tabId);
    if (rerun.delete(tabId)) void chrome.tabs.get(tabId).then((tab) => updateTab(tabId, tab.url), () => generations.delete(tabId));
  }
}

async function refreshActiveTab(): Promise<void> {
  const [tab] = await chrome.tabs.query({ active: true, currentWindow: true });
  if (tab?.id !== undefined) await updateTab(tab.id, tab.url);
}

chrome.tabs.onActivated.addListener(({ tabId }) => {
  void chrome.tabs.get(tabId).then((tab) => updateTab(tabId, tab.url), () => undefined);
});
chrome.tabs.onUpdated.addListener((tabId, changeInfo, tab) => {
  if (changeInfo.status === "complete" && tab.active) void updateTab(tabId, tab.url);
});
client.onDisconnect = () => void refreshActiveTab();
chrome.tabs.onRemoved.addListener((tabId) => {
  generations.delete(tabId);
  inline.dropTab(tabId);
  saves.dropTab(tabId);
});

async function fill(itemID: string, tabID: number): Promise<BridgeResponse & { filled?: boolean }> {
  const tab = await chrome.tabs.get(tabID);
  if (!tab.url?.startsWith("http")) return { id: 0, ok: false, error: "badRequest" };
  const response = await client.request({ type: "reveal", itemID, origin: tab.url, fields: ["username", "password"] });
  if (!response.ok) return response;
  const [result] = await chrome.scripting.executeScript({
    target: { tabId: tabID },
    func: fillFields,
    args: [response.values ?? {}, new URL(tab.url).origin],
  });
  const filled = result?.result === true;
  if (filled) {
    const origin = new URL(tab.url).origin;
    inline.recordFill(tabID, itemID, origin);
    if (response.values?.username) saves.pending.typed({ tabId: tabID, frameId: 0, origin }, response.values.username, Date.now());
  }
  return { id: response.id, ok: true, filled };
}
