import { BridgeClient } from "../bridge/client";
import type { BridgeResponse } from "../bridge/protocol";
import { fillFields } from "../content/fill";
import type { PopupMessage } from "../messages";
import { bestMatch } from "./bestMatch";

const client = new BridgeClient();

chrome.runtime.onMessage.addListener((message: PopupMessage, _sender, sendResponse) => {
  handle(message).then(sendResponse, (error: unknown) => sendResponse({ id: 0, ok: false, error: "unavailable", detail: String(error) }));
  return true;
});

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
  const [tab] = await chrome.tabs.query({ active: true, currentWindow: true });
  if (tab?.id === undefined || !isWebURL(tab.url)) return void openPopup();
  const suggestions = await client.request({ type: "suggestions", origin: tab.url });
  const item = suggestions.ok ? bestMatch(suggestions.items ?? []) : undefined;
  if (!item) return void openPopup();
  const result = await fill(item.itemID, tab.id);
  if (!result.ok) void openPopup();
});

const generations = new Map<number, number>();
const inFlight = new Set<number>();
const rerun = new Set<number>();

async function paintToolbar(tabId: number, url: string | undefined, generation: number): Promise<void> {
  const { pairID } = (await chrome.storage.local.get("pairID")) as { pairID?: string };
  const status = pairID ? await client.request({ type: "status" }) : undefined;
  const unlocked = status?.ok === true && status.state === "unlocked";
  let count = 0;
  if (unlocked && isWebURL(url)) {
    const suggestions = await client.request({ type: "suggestions", origin: url });
    count = suggestions.ok ? (suggestions.items?.length ?? 0) : 0;
  }
  if (generations.get(tabId) !== generation) return;
  const prefix = unlocked ? "icons/icon" : "icons/icon-gray";
  await chrome.action.setIcon({ path: { 16: `${prefix}-16.png`, 32: `${prefix}-32.png` } });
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
  if (changeInfo.status === "complete") void updateTab(tabId, tab.url);
});
chrome.tabs.onRemoved.addListener((tabId) => generations.delete(tabId));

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
  return { id: response.id, ok: true, filled: result?.result === true };
}
