import type { BridgeItem } from "../bridge/protocol";
import type { MenuMessage, MenuState, PickResult } from "../messages";
import { move } from "../popup/selection";
import { el, itemSummary } from "../ui/dom";
import { keyPickAllowed, type Offset, offsetAt, pointerPickAllowed, sameOffset, VisibilityGate, Zoom } from "./gate";

const token = location.hash.slice(1);
const root = document.getElementById("root") as HTMLElement;
let rows: { node: HTMLLIElement; item: BridgeItem; flash: (text: string) => void }[] = [];
let arrowed = false;
let selected = -1;
let list: HTMLUListElement | undefined;
let timer: ReturnType<typeof setTimeout> | undefined;
let lockedSince: number | undefined;
let picking = false;
const LOCKED_POLL_MS = 30_000;
const gate = new VisibilityGate();
let offset: Offset | undefined;
let offsetSince: number | undefined;
const zoom = new Zoom();

function track(event: MouseEvent) {
  if (!event.isTrusted) return;
  zoom.observe(event);
  const now = offsetAt(event, zoom.k);
  if (offset && sameOffset(now, offset)) return;
  offset = now;
  offsetSince = performance.now();
  gate.moved(offsetSince);
}
for (const type of ["pointermove", "pointerover", "pointerdown"]) addEventListener(type, track as EventListener, true);

// Picks count only while Chrome confirms the menu is unobscured, so a page can't overlay it to steal a click.
if ("isVisible" in IntersectionObserverEntry.prototype) {
  const options = { trackVisibility: true, delay: 100 } as IntersectionObserverInit;
  new IntersectionObserver((entries) => {
    for (const entry of entries) {
      if ((entry as IntersectionObserverEntry & { isVisible: boolean }).isVisible) gate.visible(performance.now());
      else gate.hidden();
    }
  }, options).observe(document.body);
} else gate.visible(performance.now());

const send = <T>(message: MenuMessage): Promise<T | undefined> => chrome.runtime.sendMessage(message).catch(() => undefined);
const close = () => void send({ kind: "menuClose", token });

function show(...nodes: Node[]) {
  clearTimeout(timer);
  rows = [];
  selected = -1;
  list = undefined;
  root.replaceChildren(...nodes);
  void send({ kind: "menuResize", token, height: Math.ceil(document.body.getBoundingClientRect().height) });
}

function card(title: string, sentence: string, action?: [string, () => void]) {
  const box = el("div", "state");
  box.append(el("h1", undefined, title), el("p", undefined, sentence));
  if (action) {
    const button = el("button", "primary small", action[0]);
    button.addEventListener("click", action[1]);
    box.append(button);
  }
  show(box);
}

function unlock() {
  lockedSince = Date.now();
  void send({ kind: "menuUnlock", token });
  clearTimeout(timer);
  timer = setTimeout(load, 1500);
}

const unavailable = () => card("Encipher didn't respond", "Make sure Encipher is open on this Mac.", ["Try Again", () => void load()]);
const expired = () => card("This menu has closed", "Click the field again to see your logins.");

async function load(): Promise<void> {
  const reply = await send<MenuState>({ kind: "menuItems", token });
  switch (reply?.state) {
    case "ready":
      lockedSince = undefined;
      return render(reply);
    case "locked":
      card("Encipher is locked", "Unlock Encipher to fill this login.", ["Unlock Encipher", unlock]);
      lockedSince ??= Date.now();
      if (Date.now() - lockedSince < LOCKED_POLL_MS) timer = setTimeout(load, 1500);
      return;
    case "notPaired":
      return card("Set up Encipher", "Connect this browser to the Encipher app on your Mac.", ["Set Up Encipher", () => void send({ kind: "menuSetUp", token })]);
    case "expired":
      return expired();
    default:
      return unavailable();
  }
}

function render(state: Extract<MenuState, { state: "ready" }>) {
  if (!state.items.length) return show(el("p", "empty", `No ${state.fieldKind === "otp" ? "codes" : "logins"} for ${state.host}.`));
  const ul = el("ul", "list");
  ul.tabIndex = 0;
  ul.setAttribute("role", "listbox");
  ul.setAttribute("aria-label", `Logins for ${state.host}`);
  const loaded = state.items.map((item, index) => ({ ...row(item, index, item.itemID === state.recent ? `Fill code for ${item.title}` : item.title), item }));
  ul.append(...loaded.map((r) => r.node));
  show(ul);
  rows = loaded;
  list = ul;
  if (document.hasFocus()) focusList();
}

function row(item: BridgeItem, index: number, title: string) {
  const li = el("li", "item");
  li.id = `item-${index}`;
  li.setAttribute("role", "option");
  li.setAttribute("aria-selected", "false");
  const summary = itemSummary(item, title);
  li.append(...summary);
  const meta = summary[1].querySelector(".meta") as HTMLElement;
  const early = el("div", "early");
  let hintTimer: ReturnType<typeof setTimeout> | undefined;
  const flash = (text: string) => {
    early.textContent = text;
    meta.replaceWith(early);
    clearTimeout(hintTimer);
    hintTimer = setTimeout(() => early.replaceWith(meta), 1500);
  };
  li.addEventListener("click", (event) => {
    if (!event.isTrusted) return;
    const at = offsetAt(event, zoom.k);
    if (pointerPickAllowed({ offset: at, recorded: offset, since: offsetSince, now: performance.now(), gateReady: gate.ready(performance.now()) })) return void pick(item);
    if (!offset || !sameOffset(at, offset)) {
      offset = undefined;
      track(event);
    }
    flash("Click again to fill");
  });
  li.addEventListener("mousemove", () => {
    if (selected !== index) select(index);
  });
  return { node: li, flash };
}

function select(index: number) {
  rows[selected]?.node.setAttribute("aria-selected", "false");
  selected = index;
  const current = rows[selected]?.node;
  current?.setAttribute("aria-selected", "true");
  current?.scrollIntoView({ block: "nearest" });
  if (current) list?.setAttribute("aria-activedescendant", current.id);
}

function focusList() {
  if (!list) return root.querySelector("button")?.focus();
  list.focus();
  if (selected < 0) select(0);
}

async function pick(item: BridgeItem) {
  if (picking || !gate.ready(performance.now())) return;
  picking = true;
  const result = await send<PickResult>({ kind: "menuPick", token, itemID: item.itemID }).finally(() => (picking = false));
  if (!result || result.ok || result.error === "busy") return;
  if (result.error === "locked") return load();
  if (result.error === "declined") return card("Not filled", "This login isn't saved for this site.");
  if (result.error === "expired") return expired();
  unavailable();
}

addEventListener("focus", focusList);
addEventListener("message", (event) => {
  if (event.data?.kind === "encipherMoved") gate.moved(performance.now());
});
document.addEventListener("keydown", (event) => {
  if (event.key === "Escape") return close();
  if (event.key === "ArrowDown" || event.key === "ArrowUp") {
    if (!rows.length) return;
    event.preventDefault();
    if (event.isTrusted) arrowed = true;
    select(move(selected, event.key === "ArrowDown" ? 1 : -1, rows.length));
  } else if (event.key === "Enter" && rows.length && !(event.target instanceof HTMLButtonElement)) {
    event.preventDefault();
    const allowed = event.isTrusted && keyPickAllowed({ arrowed, gateReady: gate.ready(performance.now()) });
    arrowed = false;
    if (selected < 0) select(0);
    if (allowed) void pick(rows[selected].item);
    else rows[selected].flash("Press ↓ to choose, then Return");
  }
});

void load();
