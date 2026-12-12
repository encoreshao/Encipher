import type { BridgeItem, BridgeRequest, BridgeResponse, ConnectionState } from "../bridge/protocol";
import type { PopupMessage } from "../messages";

const root = document.getElementById("root") as HTMLElement;
const search = document.getElementById("search") as HTMLInputElement;
let tab: chrome.tabs.Tab | undefined;
let timer: ReturnType<typeof setTimeout> | undefined;
let codeTimers: ReturnType<typeof setInterval>[] = [];

const send = <T>(message: PopupMessage): Promise<T> => chrome.runtime.sendMessage(message);
const request = (r: BridgeRequest) => send<BridgeResponse>({ kind: "request", request: r });

function el<K extends keyof HTMLElementTagNameMap>(tag: K, className?: string, text?: string): HTMLElementTagNameMap[K] {
  const node = document.createElement(tag);
  if (className) node.className = className;
  if (text !== undefined) node.textContent = text;
  return node;
}

function button(label: string, action: () => void, primary = false): HTMLButtonElement {
  const node = el("button", primary ? "primary" : undefined, label);
  node.addEventListener("click", action);
  return node;
}

function show(...nodes: Node[]) {
  codeTimers.forEach(clearInterval);
  codeTimers = [];
  root.replaceChildren(...nodes);
}

function message(text: string, ...actions: HTMLElement[]) {
  const box = el("div", "message");
  box.append(el("p", undefined, text), ...actions);
  search.hidden = true;
  show(box);
}

async function refresh(): Promise<void> {
  clearTimeout(timer);
  const state = await send<ConnectionState>({ kind: "state" });
  if (state.kind !== "ready") return renderState(state);
  const status = await request({ type: "status" });
  if (!status.ok) {
    const after = await send<ConnectionState>({ kind: "state" });
    return after.kind === "ready" ? message("Encipher didn't respond.", button("Retry", refresh, true)) : renderState(after);
  }
  if (status.state === "locked") {
    message("Encipher is locked.", button("Unlock Encipher", () => void request({ type: "unlock" }), true));
    timer = setTimeout(refresh, 1500);
    return;
  }
  search.hidden = false;
  await renderItems();
}

function renderState(state: ConnectionState): void | Promise<void> {
  switch (state.kind) {
    case "notConnected":
      return message("Encipher can't reach Chrome yet. In Encipher, open Settings › Browsers and click Set Up…", button("Retry", refresh, true));
    case "appUnavailable":
      return message("Encipher didn't open.", button("Retry", refresh, true));
    case "unpaired":
      return message(
        "Connect this browser to the Encipher app on your Mac.",
        button("Connect to Encipher", async () => {
          renderState(await send<ConnectionState>({ kind: "pair" }));
        }, true),
      );
    case "pairing":
      timer = setTimeout(refresh, 1000);
      if (state.code.length === 0) return message("Waiting for Encipher…");
      return message("Check that Encipher shows the same words, then click Connect there.", el("div", "words", state.code.join("  ")));
    case "versionMismatch":
      return message(state.update === "app" ? "Update Encipher to use this extension." : "Update the Encipher extension.");
    case "ready":
      return refresh();
  }
}

async function renderItems() {
  const query = search.value.trim();
  const response = query ? await request({ type: "search", query }) : await request({ type: "suggestions", origin: tab?.url ?? "" });
  if (!response.ok) return response.error === "locked" ? refresh() : message("Encipher didn't respond.", button("Retry", refresh, true));
  const items = response.items ?? [];
  const list = el("ul");
  list.append(...items.map(row));
  const heading = el("h2", undefined, query ? "Results" : "Suggested for this site");
  show(heading, items.length ? list : el("p", "sub", query ? "No matches." : "No logins saved for this site. Search to find one."));
}

function faviconURL(url: string): string {
  const page = url.includes("://") ? url : `https://${url}`;
  return chrome.runtime.getURL(`/_favicon/?pageUrl=${encodeURIComponent(page)}&size=32`);
}

function row(item: BridgeItem): HTMLLIElement {
  const li = el("li", "item");
  const icon = el("img", "icon");
  if (item.url) icon.src = faviconURL(item.url);
  icon.alt = "";
  const actions = el("div", "actions");
  actions.append(
    button("Fill", () => void fill(item), true),
    button("User", () => void copy(item, "username")),
    button("Pass", () => void copy(item, "password")),
  );
  li.append(icon, el("div", "title", item.title), actions, el("div", "sub", `${item.username} · ${item.vaultName}`));
  if (item.hasTOTP) li.append(codeView(item));
  return li;
}

function codeView(item: BridgeItem): HTMLElement {
  const view = el("div", "sub");
  let remaining = 0;
  const load = async () => {
    const response = await request({ type: "totp", itemID: item.itemID });
    if (!response.ok || !response.values?.totp) return;
    remaining = response.secondsRemaining ?? 30;
    view.replaceChildren(el("span", "code", response.values.totp), ` · ${remaining}s `, button("Copy code", () => void copy(item, "totp")));
  };
  void load();
  codeTimers.push(
    setInterval(() => {
      remaining -= 1;
      if (remaining <= 0) void load();
      else if (view.childNodes[1]) view.childNodes[1].textContent = ` · ${remaining}s `;
    }, 1000),
  );
  return view;
}

async function fill(item: BridgeItem) {
  if (tab?.id === undefined) return;
  const result = await send<BridgeResponse & { filled?: boolean }>({ kind: "fill", itemID: item.itemID, tabID: tab.id });
  if (result.ok && result.filled) return window.close();
  if (result.error === "locked") return refresh();
  if (result.error === "declined") return message("Not filled: this login isn't saved for this site.", button("Back", refresh));
  if (result.ok) return message("No login form found on this page. Copy the password instead.", button("Back", refresh));
  if (result.error === "badRequest") return message("This page can't be filled.", button("Back", refresh));
  message("Encipher didn't respond.", button("Retry", refresh, true));
}

async function copy(item: BridgeItem, field: "username" | "password" | "totp"): Promise<void> {
  const response = await request({ type: "copy", itemID: item.itemID, field });
  if (response.ok) return window.close();
  if (response.error === "locked") return refresh();
  message("Encipher didn't respond.", button("Retry", refresh, true));
}

let searchTimer: ReturnType<typeof setTimeout> | undefined;
search.addEventListener("input", () => {
  clearTimeout(searchTimer);
  searchTimer = setTimeout(() => void renderItems(), 150);
});

chrome.tabs.query({ active: true, currentWindow: true }).then(([active]) => {
  tab = active;
  void refresh();
});
