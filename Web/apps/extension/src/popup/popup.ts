import type { BridgeItem, BridgeRequest, BridgeResponse, ConnectionState, Field } from "../bridge/protocol";
import type { PopupMessage } from "../messages";
import { icon } from "../ui/icons";
import { vaultColor } from "../ui/palette";
import { move } from "./selection";

const root = document.getElementById("root") as HTMLElement;
const search = document.getElementById("search") as HTMLInputElement;
const lockButton = document.getElementById("lock") as HTMLButtonElement;
let tab: chrome.tabs.Tab | undefined;
let timer: ReturnType<typeof setTimeout> | undefined;
let codeTimers: ReturnType<typeof setInterval>[] = [];
let rows: { node: HTMLLIElement; item: BridgeItem }[] = [];
let selected = -1;

const send = <T>(message: PopupMessage): Promise<T> => chrome.runtime.sendMessage(message);
const request = (r: BridgeRequest) => send<BridgeResponse>({ kind: "request", request: r });

function el<K extends keyof HTMLElementTagNameMap>(tag: K, className?: string, text?: string): HTMLElementTagNameMap[K] {
  const node = document.createElement(tag);
  if (className) node.className = className;
  if (text !== undefined) node.textContent = text;
  return node;
}

function button(label: string, action: () => void): HTMLButtonElement {
  const node = el("button", "primary", label);
  node.addEventListener("click", action);
  return node;
}

function iconButton(name: Parameters<typeof icon>[0], label: string, action: () => void): HTMLButtonElement {
  const node = el("button", "icon-button");
  node.setAttribute("aria-label", label);
  node.title = label;
  node.append(icon(name));
  node.addEventListener("click", action);
  return node;
}

function show(...nodes: Node[]) {
  codeTimers.forEach(clearInterval);
  codeTimers = [];
  rows = [];
  selected = -1;
  root.replaceChildren(...nodes);
}

function card(title: string, sentence?: string, ...extra: HTMLElement[]) {
  const box = el("div", "state");
  const appIcon = el("img");
  appIcon.src = "icons/icon-128.png";
  appIcon.alt = "";
  box.append(appIcon, el("h1", undefined, title));
  if (sentence) box.append(el("p", undefined, sentence));
  box.append(...extra);
  search.hidden = true;
  lockButton.hidden = true;
  show(box);
}

const unavailable = () => card("Encipher didn't respond", "Make sure Encipher is open on this Mac, then try again.", button("Try Again", refresh));

function locked() {
  card("Encipher is locked", "Unlock Encipher to fill and copy your logins.", button("Unlock Encipher", () => void request({ type: "unlock" })));
  timer = setTimeout(refresh, 1500);
}

async function refresh(): Promise<void> {
  clearTimeout(timer);
  const state = await send<ConnectionState>({ kind: "state" });
  if (state.kind !== "ready") return renderState(state);
  const status = await request({ type: "status" });
  if (!status.ok) {
    const after = await send<ConnectionState>({ kind: "state" });
    return after.kind === "ready" ? unavailable() : renderState(after);
  }
  if (status.state === "locked") return locked();
  const listWasHidden = search.hidden;
  search.hidden = false;
  lockButton.hidden = false;
  if (listWasHidden) search.focus();
  void send({ kind: "refreshToolbar" });
  await renderItems();
}

async function lock() {
  clearTimeout(timer);
  const response = await request({ type: "lock" });
  if (!response.ok) return refresh();
  void send({ kind: "refreshToolbar" });
  locked();
}

function setUpEncipher() {
  card("Set up Encipher", "Connect this browser to the Encipher app on your Mac.", button("Set Up Encipher", async () => {
    await send({ kind: "openWelcome" });
    window.close();
  }));
}

function renderState(state: ConnectionState): void | Promise<void> {
  switch (state.kind) {
    case "notConnected":
    case "unpaired":
      return setUpEncipher();
    case "appUnavailable":
      return unavailable();
    case "pairing":
      timer = setTimeout(refresh, 1000);
      if (state.code.length === 0) return card("Waiting for Encipher", "Click Allow in Encipher to connect this browser.");
      return card("Confirm the words", "Check that Encipher shows the same words, then click Connect there.", el("div", "words", state.code.join(" ")));
    case "versionMismatch":
      return state.update === "app"
        ? card("Update Encipher", "Update Encipher on your Mac to use this extension.")
        : card("Update the extension", "Update the Encipher extension in Chrome to keep using it.");
    case "ready":
      return refresh();
  }
}

function host(): string {
  try {
    const url = new URL(tab?.url ?? "");
    return url.protocol.startsWith("http") && url.hostname ? url.hostname.replace(/^www\./, "") : "";
  } catch {
    return "";
  }
}

async function renderItems() {
  const query = search.value.trim();
  const response = query ? await request({ type: "search", query }) : await request({ type: "suggestions", origin: tab?.url ?? "" });
  if (!response.ok) return response.error === "locked" ? refresh() : unavailable();
  const items = response.items ?? [];
  const site = host() || "this site";
  const list = el("ul", "list");
  list.setAttribute("role", "listbox");
  list.setAttribute("aria-label", query ? "Results" : `Suggested for ${site}`);
  const heading = el("h2", "section", query ? "Results" : `Suggested for ${site}`);
  const empty = el("p", "empty", query ? "No logins match. Try another word." : `No logins for ${site}. Search to find one.`);
  show(heading, items.length ? list : empty);
  rows = items.map((item, index) => ({ node: row(item, index), item }));
  list.append(...rows.map((r) => r.node));
}

function faviconURL(url: string): string {
  const page = url.includes("://") ? url : `https://${url}`;
  return chrome.runtime.getURL(`/_favicon/?pageUrl=${encodeURIComponent(page)}&size=32`);
}

function select(index: number, scroll: boolean) {
  rows[selected]?.node.setAttribute("aria-selected", "false");
  selected = index;
  const current = rows[selected]?.node;
  current?.setAttribute("aria-selected", "true");
  if (current) search.setAttribute("aria-activedescendant", current.id);
  else search.removeAttribute("aria-activedescendant");
  if (scroll) current?.scrollIntoView({ block: "nearest" });
}

function row(item: BridgeItem, index: number): HTMLLIElement {
  const li = el("li", "item");
  li.id = `item-${index}`;
  li.setAttribute("role", "option");
  li.setAttribute("aria-selected", "false");
  const tile = el("div", "tile");
  if (item.url) {
    const favicon = el("img");
    favicon.src = faviconURL(item.url);
    favicon.alt = "";
    tile.append(favicon);
  } else tile.textContent = item.title.slice(0, 1).toUpperCase();
  const dot = el("span", "dot");
  dot.style.background = vaultColor(item.vaultColorIndex);
  const meta = el("div", "meta");
  meta.append(el("span", undefined, item.username), dot, el("span", undefined, item.vaultName));
  const text = el("div");
  text.append(el("div", "title", item.title), meta);
  const actions = el("div", "actions");
  const fillButton = el("button", "primary small", "Fill");
  fillButton.addEventListener("click", () => void fill(item));
  actions.append(
    fillButton,
    iconButton("person", "Copy username", () => void copy(item, "username")),
    iconButton("key", "Copy password", () => void copy(item, "password")),
  );
  if (item.hasTOTP) actions.append(iconButton("clock", "Copy code", () => void copy(item, "totp")));
  actions.addEventListener("click", (event) => event.stopPropagation());
  li.append(tile, text, actions);
  if (item.hasTOTP) li.append(codeView(item));
  li.addEventListener("click", () => void fill(item));
  li.addEventListener("mousemove", () => {
    if (selected !== index) select(index, false);
  });
  return li;
}

const grouped = (code: string) => (code.length > 4 ? `${code.slice(0, Math.ceil(code.length / 2))} ${code.slice(Math.ceil(code.length / 2))}` : code);

function ring(): { svg: SVGSVGElement; set: (fraction: number) => void } {
  const ns = "http://www.w3.org/2000/svg";
  const svg = document.createElementNS(ns, "svg");
  svg.setAttribute("viewBox", "0 0 14 14");
  svg.setAttribute("class", "ring");
  svg.setAttribute("aria-hidden", "true");
  const circle = (className: string) => {
    const c = document.createElementNS(ns, "circle");
    c.setAttribute("cx", "7");
    c.setAttribute("cy", "7");
    c.setAttribute("r", "5");
    c.setAttribute("class", className);
    svg.append(c);
    return c;
  };
  circle("track");
  const arc = circle("arc");
  return { svg, set: (fraction) => arc.setAttribute("stroke-dashoffset", String(31.4 * (1 - fraction))) };
}

function codeView(item: BridgeItem): HTMLElement {
  const view = el("div", "code");
  const digits = el("span");
  const countdown = ring();
  let remaining = 0;
  let period = 30;
  const load = async () => {
    const response = await request({ type: "totp", itemID: item.itemID });
    if (!response.ok || !response.values?.totp) return;
    remaining = response.secondsRemaining ?? 30;
    period = Math.max(30, remaining);
    digits.textContent = grouped(response.values.totp);
    countdown.set(remaining / period);
    if (!view.childNodes.length) view.append(digits, countdown.svg);
  };
  void load();
  codeTimers.push(
    setInterval(() => {
      remaining -= 1;
      if (remaining <= 0) void load();
      else countdown.set(remaining / period);
    }, 1000),
  );
  return view;
}

async function fill(item: BridgeItem) {
  if (tab?.id === undefined) return;
  const result = await send<BridgeResponse & { filled?: boolean }>({ kind: "fill", itemID: item.itemID, tabID: tab.id });
  if (result.ok && result.filled) return window.close();
  if (result.error === "locked") return refresh();
  if (result.error === "declined") return card("Not filled", "This login isn't saved for this site.", button("Back", refresh));
  if (result.ok) return card("No login form found", "Copy the password instead.", button("Back", refresh));
  if (result.error === "badRequest") return card("Can't fill this page", "Copy the password instead.", button("Back", refresh));
  unavailable();
}

async function copy(item: BridgeItem, field: Field): Promise<void> {
  const response = await request({ type: "copy", itemID: item.itemID, field });
  if (response.ok) {
    document.body.append(el("div", "toast", "Copied"));
    setTimeout(() => window.close(), 700);
    return;
  }
  if (response.error === "locked") return refresh();
  unavailable();
}

lockButton.append(icon("lock"));
lockButton.addEventListener("click", () => void lock());

let searchTimer: ReturnType<typeof setTimeout> | undefined;
search.addEventListener("input", () => {
  clearTimeout(searchTimer);
  select(-1, false);
  searchTimer = setTimeout(() => void renderItems(), 150);
});

document.addEventListener("keydown", (event) => {
  if (event.key === "Escape") return window.close();
  if (event.key === "ArrowDown" || event.key === "ArrowUp") {
    if (!rows.length) return;
    event.preventDefault();
    select(move(selected, event.key === "ArrowDown" ? 1 : -1, rows.length), true);
  } else if (event.key === "Enter" && !(event.target instanceof HTMLButtonElement) && rows[selected]) {
    event.preventDefault();
    void fill(rows[selected].item);
  }
});

chrome.tabs.query({ active: true, currentWindow: true }).then(([active]) => {
  tab = active;
  void refresh();
});
