import type { ContentMessage, ToContent } from "../messages";
import { detectFields, type FieldKind } from "./detect";
import { fillFields, fillOTP } from "./fill";
import { createOverlay, iconPosition, MENU_WIDTH, menuPosition, place } from "./overlay";

const overlay = createOverlay();
const fields = new Map<HTMLInputElement, { kind: FieldKind; icon: HTMLElement }>();
const autoOpened = new WeakSet<HTMLInputElement>();
let menu: { field: HTMLInputElement; kind: FieldKind; frame: HTMLIFrameElement; height: number } | undefined;
let opening = 0;
let gesture: { target: EventTarget | null; at: number } | undefined;
let tabAt: number | undefined;
const GESTURE_MS = 1_000;
const menuOrigin = new URL(chrome.runtime.getURL("")).origin;

const viewport = () => ({ width: innerWidth, height: innerHeight });

function layout() {
  for (const [field, { icon }] of fields) place(icon, iconPosition(field.getBoundingClientRect(), viewport()));
  if (menu) place(menu.frame, menuPosition(menu.field.getBoundingClientRect(), viewport(), { width: MENU_WIDTH, height: menu.height }));
}

let frameRequest = 0;
const scheduleLayout = () => {
  frameRequest ||= requestAnimationFrame(() => {
    frameRequest = 0;
    layout();
  });
};

function refresh() {
  const found = new Map(detectFields(document).map((f) => [f.element, f.kind]));
  for (const [field, entry] of fields) {
    if (found.get(field) === entry.kind) continue;
    entry.icon.remove();
    fields.delete(field);
    if (menu?.field === field) closeMenu();
  }
  for (const [field, kind] of found) {
    if (!fields.has(field)) fields.set(field, { kind, icon: overlay.icon(() => (menu?.field === field ? closeMenu() : void openMenu(field, kind, false))) });
  }
  if (fields.size) overlay.attach();
  layout();
}

function closeMenu() {
  opening++;
  if (menu && document.activeElement === overlay.host) menu.field.focus();
  menu?.frame.remove();
  menu = undefined;
}

// The menu restarts its click delay on every move, so a page can't slide a row under a resting cursor.
function watchMoves(frame: HTMLIFrameElement, last = "") {
  if (menu?.frame !== frame) return;
  const r = frame.getBoundingClientRect();
  const now = `${r.x},${r.y},${r.width},${r.height}`;
  if (now !== last) frame.contentWindow?.postMessage({ kind: "encipherMoved" }, menuOrigin);
  requestAnimationFrame(() => watchMoves(frame, now));
}

async function openMenu(field: HTMLInputElement, kind: FieldKind, focusMenu: boolean): Promise<boolean> {
  closeMenu();
  autoOpened.add(field);
  const attempt = opening;
  const message: ContentMessage = { kind: "openMenu", fieldKind: kind };
  const reply = (await chrome.runtime.sendMessage(message).catch(() => undefined)) as { token?: string } | undefined;
  if (!reply?.token || attempt !== opening || !field.isConnected) return false;
  const frame = overlay.menu(chrome.runtime.getURL(`menu.html#${reply.token}`));
  menu = { field, kind, frame, height: 0 };
  if (focusMenu) frame.addEventListener("load", () => frame.focus(), { once: true });
  watchMoves(frame);
  overlay.attach();
  layout();
  return true;
}

function codeFields(): HTMLInputElement[] {
  const target = menu?.kind === "otp" ? menu.field : undefined;
  const codes = detectFields(document).filter((f) => f.kind === "otp").map((f) => f.element);
  return target ? codes.filter((code) => code.form === target.form) : codes;
}

function openAtFocus(): Promise<boolean> {
  refresh();
  const focused = document.activeElement instanceof HTMLInputElement ? document.activeElement : undefined;
  const entry = focused && fields.get(focused);
  if (focused && entry) return openMenu(focused, entry.kind, true);
  for (const [field, { kind }] of fields) {
    if (iconPosition(field.getBoundingClientRect(), viewport())) return openMenu(field, kind, true);
  }
  return Promise.resolve(false);
}

chrome.runtime.onMessage.addListener((message: ToContent, sender, sendResponse) => {
  if (sender.id !== chrome.runtime.id) return false;
  switch (message.kind) {
    case "fill":
      if (menu && message.origin === location.origin) {
        if (message.values.totp !== undefined) fillOTP(message.values.totp, message.origin, codeFields());
        else fillFields(message.values, message.origin, menu.field.form ?? menu.field.closest("[role=form], dialog") ?? document);
      }
      closeMenu();
      return false;
    case "closeMenu":
      closeMenu();
      return false;
    case "resizeMenu":
      if (!menu) return false;
      menu.height = message.height;
      menu.frame.style.height = `${message.height}px`;
      layout();
      return false;
    case "openMenuAtFocus":
      void openAtFocus().then(sendResponse);
      return true;
  }
});

function autoOpen(field: HTMLInputElement) {
  const entry = fields.get(field);
  if (!entry || field.value || autoOpened.has(field) || menu?.field === field) return;
  void openMenu(field, entry.kind, false);
}

document.addEventListener(
  "focusin",
  (event) => {
    const field = event.target as HTMLInputElement;
    if (field instanceof HTMLInputElement && !fields.has(field)) refresh();
    if (tabAt !== undefined && performance.now() - tabAt < GESTURE_MS) gesture = { target: field, at: tabAt };
    tabAt = undefined;
    // Pages can focus fields from script; only a real click or Tab may open the menu.
    const byUser = gesture && performance.now() - gesture.at < GESTURE_MS && gesture.target === field;
    if (byUser) autoOpen(field);
  },
  true,
);
document.addEventListener(
  "focusout",
  (event) => {
    if (!menu || event.target !== menu.field) return;
    setTimeout(() => {
      if (menu && document.activeElement !== menu.field && document.activeElement !== overlay.host) closeMenu();
    });
  },
  true,
);
document.addEventListener(
  "pointerdown",
  (event) => {
    if (!event.isTrusted) return;
    const target = event.target instanceof Element ? (event.target.closest("label")?.control ?? event.target) : event.target;
    // Fields shown by a style or class change aren't observed, so detect them when the user reaches one.
    if (target instanceof HTMLInputElement && !fields.has(target)) refresh();
    gesture = { target, at: performance.now() };
    if (target === document.activeElement) autoOpen(target as HTMLInputElement);
  },
  true,
);
document.addEventListener(
  "mousedown",
  (event) => {
    if (menu && event.target !== menu.field && event.target !== overlay.host) closeMenu();
  },
  true,
);
document.addEventListener(
  "keydown",
  (event) => {
    if (event.isTrusted && event.key === "Tab") tabAt = performance.now();
    if (!menu || event.target !== menu.field) return;
    if (event.key === "Escape") closeMenu();
    else if (event.key === "ArrowDown") {
      event.preventDefault();
      menu.frame.focus();
    }
  },
  true,
);

let pending: ReturnType<typeof setTimeout> | undefined;
new MutationObserver(() => {
  pending ??= setTimeout(() => {
    pending = undefined;
    refresh();
  }, 100);
}).observe(document.documentElement, {
  childList: true,
  subtree: true,
  attributes: true,
  attributeFilter: ["type", "hidden", "disabled", "readonly", "autocomplete"],
});
addEventListener("scroll", scheduleLayout, { capture: true, passive: true });
addEventListener("resize", scheduleLayout, { passive: true });
refresh();
