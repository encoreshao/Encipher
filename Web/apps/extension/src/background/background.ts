import { BridgeClient } from "../bridge/client";
import type { BridgeResponse } from "../bridge/protocol";
import { fillFields } from "../content/fill";
import type { PopupMessage } from "../messages";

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
  }
}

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
