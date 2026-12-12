import type { ConnectionState } from "../bridge/protocol";
import type { PopupMessage } from "../messages";

const GIVE_UP_MS = 120_000;
const root = document.getElementById("root") as HTMLElement;
const send = <T>(message: PopupMessage): Promise<T> => chrome.runtime.sendMessage(message);

type Mode = "idle" | "needsApp" | "retrying" | "gaveUp" | "unavailable";
let mode: Mode = "idle";
let retryStartedAt = 0;
let ticks = 0;
let showing = "";
let readying = false;
let poll: ReturnType<typeof setInterval> | undefined;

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

function show(key: string, ...nodes: Node[]) {
  if (key === showing) return;
  showing = key;
  root.replaceChildren(...nodes);
}

function tryAgain() {
  mode = "idle";
  void tick();
}

function connect() {
  void send<ConnectionState>({ kind: "pair" }).then(render);
}

function openEncipherLink(): HTMLAnchorElement {
  const link = el("a", "primary", "Open Encipher");
  link.href = "encipher://connect/chrome";
  link.addEventListener("click", () => {
    mode = "retrying";
    retryStartedAt = Date.now();
    ticks = 0;
    show("retrying", el("h1", undefined, "Waiting for Encipher"), el("p", undefined, "Click Allow in Encipher to let it connect to Chrome."));
  });
  return link;
}

async function shortcuts(): Promise<HTMLElement> {
  const list = el("ul", "shortcuts");
  for (const command of await chrome.commands.getAll()) {
    if (!command.description) continue;
    list.append(el("li", undefined, `${command.description}: ${command.shortcut || "Not set"}`));
  }
  return list;
}

async function renderReady() {
  if (showing === "ready" || readying) return;
  readying = true;
  clearInterval(poll);
  show(
    "ready",
    el("h1", undefined, "You're all set"),
    el("ol", "steps"),
    await shortcuts(),
    el("p", undefined, "Disconnect any time in Encipher › Settings › Browsers."),
  );
  const steps = root.querySelector(".steps");
  steps?.append(el("li", undefined, "Click the puzzle icon in Chrome's toolbar, then the pin next to Encipher."));
  void send({ kind: "refreshToolbar" });
}

function render(state: ConnectionState): void | Promise<void> {
  if (state.kind === "ready") return renderReady();
  if (state.kind === "pairing") {
    mode = "idle";
    if (state.code.length === 0) return show("waiting", el("h1", undefined, "Waiting for Encipher…"));
    return show(
      `words:${state.code.join(" ")}`,
      el("h1", undefined, "Confirm the words"),
      el("div", "words", state.code.join("  ")),
      el("p", undefined, "Check Encipher shows the same words, then click Connect there."),
    );
  }
  if (state.kind === "versionMismatch") {
    return show("version", el("p", undefined, state.update === "app" ? "Update Encipher to use this extension." : "Update the Encipher extension."));
  }
  if (mode === "retrying") return;
  if (mode === "idle" && state.kind === "appUnavailable") mode = "unavailable";
  else if (mode === "idle" && state.kind === "notConnected") mode = "needsApp";
  if (mode === "unavailable") {
    return show("unavailable", el("h1", undefined, "Encipher didn't respond"), el("p", undefined, "Make sure Encipher is installed on this Mac."), button("Try Again", tryAgain));
  }
  if (mode === "needsApp") return show("needsApp", el("h1", undefined, "Open Encipher to finish setup"), openEncipherLink());
  if (mode === "gaveUp") return show("gaveUp", el("h1", undefined, "Encipher didn't finish setting up."), button("Try Again", tryAgain));
  return show("connect", el("h1", undefined, "Connect to Encipher"), button("Connect to Encipher", connect));
}

async function tick() {
  const state = await send<ConnectionState>({ kind: "state" });
  if (mode === "retrying") {
    if (state.kind === "ready" || state.kind === "pairing") mode = "idle";
    else if (Date.now() - retryStartedAt >= GIVE_UP_MS) mode = "gaveUp";
    else if (ticks++ % 2 === 0) {
      void send<ConnectionState>({ kind: "pair" });
      return;
    } else return;
  }
  await render(state);
}

void tick();
poll = setInterval(() => void tick(), 1000);
