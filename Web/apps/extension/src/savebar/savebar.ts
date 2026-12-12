import { keyPickAllowed, stillnessGate } from "../menu/gate";
import type { BarMessage, BarResult, BarState } from "../messages";
import { el } from "../ui/dom";

const token = location.hash.slice(1);
const root = document.getElementById("root") as HTMLElement;
const gate = stillnessGate();
const LOCKED_POLL_MS = 30_000;
let keyed = false;
let busy = false;
let lockedSince: number | undefined;
let timer: ReturnType<typeof setTimeout> | undefined;

const send = <T>(message: BarMessage): Promise<T | undefined> => chrome.runtime.sendMessage(message).catch(() => undefined);
const close = () => void send({ kind: "barClose", token });

function show(title: string, detail?: string, buttons: HTMLButtonElement[] = [], extra?: Node) {
  clearTimeout(timer);
  const head = el("div", "head");
  const logo = el("img");
  logo.src = "icons/icon-32.png";
  logo.alt = "";
  const text = el("div");
  const heading = el("h1", undefined, title);
  heading.id = "title";
  text.append(heading);
  if (detail !== undefined) text.append(el("p", undefined, detail));
  head.append(logo, text);
  const nodes: Node[] = [head];
  if (extra) nodes.push(extra);
  if (buttons.length) {
    const row = el("div", "buttons");
    row.append(...buttons);
    nodes.push(row);
  }
  root.replaceChildren(...nodes);
  void send({ kind: "barResize", token, height: Math.ceil(document.body.getBoundingClientRect().height) });
}

let hintTimer: ReturnType<typeof setTimeout> | undefined;
function hint(text: string) {
  const detail = root.querySelector(".head p");
  if (!detail) return;
  const early = el("p", "early", text);
  detail.replaceWith(early);
  clearTimeout(hintTimer);
  hintTimer = setTimeout(() => early.replaceWith(detail), 1500);
}

function button(label: string, className: string, action: () => void): HTMLButtonElement {
  const node = el("button", className, label);
  node.addEventListener("click", (event) => {
    if (!event.isTrusted) return;
    // Return and Space produce a click with no pointer behind it.
    const byKey = event.detail === 0;
    const allowed = byKey ? keyPickAllowed({ arrowed: keyed, gateReady: gate.ready() }) : gate.pointerAllowed(event);
    if (byKey) keyed = false;
    if (allowed) return action();
    hint(byKey ? "Press ← or → to choose, then Return" : "Click again");
  });
  return node;
}

function notNow() {
  void send({ kind: "barNotNow", token });
  close();
}

function unlock() {
  lockedSince = Date.now();
  void send({ kind: "barUnlock", token });
  clearTimeout(timer);
  timer = setTimeout(load, 1500);
}

async function write(message: Extract<BarMessage, { kind: "barSave" | "barUpdate" }>) {
  if (busy) return;
  busy = true;
  const result = await send<BarResult>(message).finally(() => (busy = false));
  if (result?.ok) {
    show(message.kind === "barSave" ? "Saved" : "Password updated");
    setTimeout(close, 2000);
    return;
  }
  failed(result);
}

function failed(result: BarResult | undefined) {
  if (result?.ok || result?.error === "busy") return;
  if (result?.error === "locked") return load();
  if (result?.error === "expired") return close();
  show("Encipher didn't respond", "Make sure Encipher is open on this Mac.", [button("Not now", "primary", notNow)]);
}

async function load(): Promise<void> {
  const state = await send<BarState>({ kind: "barState", token });
  if (!state || "expired" in state) return close();
  if (state.locked) {
    show("Unlock Encipher to save this login", state.host, [button("Not now", "secondary", notNow), button("Unlock", "primary", unlock)]);
    if (lockedSince !== undefined && Date.now() - lockedSince < LOCKED_POLL_MS) timer = setTimeout(load, 1500);
    return;
  }
  lockedSince = undefined;
  if (state.action === "update") {
    show(`Update password for ${state.username || state.host}?`, state.host, [button("Not now", "secondary", notNow), button("Update", "primary", () => void write({ kind: "barUpdate", token }))]);
    return;
  }
  let picker: HTMLSelectElement | undefined;
  if (state.vaults.length > 1) {
    picker = el("select");
    picker.setAttribute("aria-label", "Vault");
    for (const vault of state.vaults) picker.append(new Option(vault.name, vault.vaultID));
  }
  const save = () => void write({ kind: "barSave", token, vaultID: picker?.value });
  show(`Save login for ${state.host}?`, state.username || "No username", [button("Never for this site", "secondary leading", never), button("Not now", "secondary", notNow), button("Save", "primary", save)], picker);
}

async function never() {
  const result = await send<BarResult>({ kind: "barNever", token });
  if (result?.ok) return close();
  failed(result);
}

document.addEventListener("keydown", (event) => {
  if (!event.isTrusted) return;
  if (event.key === "Escape") return notNow();
  if (event.key !== "ArrowLeft" && event.key !== "ArrowRight") return;
  const buttons = Array.from(root.querySelectorAll("button"));
  const at = buttons.indexOf(document.activeElement as HTMLButtonElement);
  if (at < 0 && document.activeElement instanceof HTMLSelectElement) return;
  event.preventDefault();
  keyed = true;
  const step = event.key === "ArrowRight" ? 1 : -1;
  buttons[at < 0 ? (step > 0 ? 0 : buttons.length - 1) : (at + step + buttons.length) % buttons.length]?.focus();
});

void load();
