export interface Box {
  left: number;
  top: number;
  width: number;
  height: number;
}
interface Size {
  width: number;
  height: number;
}

const ICON = 16;
const INSET = 12;
const MIN_FIELD_WIDTH = 48;
const GAP = 4;
const MARGIN = 4;
export const MENU_WIDTH = 280;
const BAR_WIDTH = 360;
const BAR_INSET = 16;

export function iconPosition(rect: Box, viewport: Size): { left: number; top: number } | null {
  if (rect.width < MIN_FIELD_WIDTH || rect.height < ICON) return null;
  if (rect.left + rect.width <= 0 || rect.top + rect.height <= 0 || rect.left >= viewport.width || rect.top >= viewport.height) return null;
  return { left: Math.round(rect.left + rect.width - ICON - INSET), top: Math.round(rect.top + (rect.height - ICON) / 2) };
}

export function menuPosition(rect: Box, viewport: Size, size: Size): { left: number; top: number } {
  const below = rect.top + rect.height + GAP;
  const above = rect.top - GAP - size.height;
  const top = below + size.height > viewport.height && above >= 0 ? above : below;
  const left = Math.min(Math.max(rect.left, MARGIN), viewport.width - size.width - MARGIN);
  return { left: Math.round(left), top: Math.round(top) };
}

const css = () => `
:host { all: initial; }
.icon {
  all: initial; position: fixed; width: ${ICON}px; height: ${ICON}px; cursor: pointer; opacity: 0.8;
  background: url("${chrome.runtime.getURL("icons/icon-32.png")}") center / ${ICON}px no-repeat;
}
.icon:hover { opacity: 1; }
iframe {
  all: initial; position: fixed; width: ${MENU_WIDTH}px; height: 0; border: 0; border-radius: 12px;
  box-shadow: 0 8px 28px rgb(0 0 0 / 0.22), 0 0 0 0.5px rgb(0 0 0 / 0.14);
}
iframe.savebar { top: ${BAR_INSET}px; right: ${BAR_INSET}px; width: ${BAR_WIDTH}px; }
[hidden] { display: none; }
`;

/** One page-level host with a closed shadow root, so the page can neither restyle nor read what Encipher draws. */
export function createOverlay() {
  const host = document.createElement("encipher-overlay");
  host.style.cssText = "all: initial !important; position: fixed !important; top: 0 !important; left: 0 !important; width: 0 !important; height: 0 !important; z-index: 2147483647 !important;";
  const root = host.attachShadow({ mode: "closed" });
  const style = document.createElement("style");
  style.textContent = css();
  root.append(style);

  return {
    host,
    attach() {
      if (!host.isConnected) document.documentElement.append(host);
    },
    icon(onClick: () => void): HTMLElement {
      const icon = document.createElement("div");
      icon.className = "icon";
      icon.title = "Encipher";
      icon.setAttribute("aria-hidden", "true");
      icon.addEventListener("mousedown", (event) => event.preventDefault());
      icon.addEventListener("click", (event) => {
        if (event.isTrusted) onClick();
      });
      root.append(icon);
      return icon;
    },
    menu(src: string, className = ""): HTMLIFrameElement {
      const frame = document.createElement("iframe");
      frame.src = src;
      frame.title = "Encipher";
      frame.className = className;
      root.append(frame);
      return frame;
    },
  };
}

export function place(node: HTMLElement, at: { left: number; top: number } | null): void {
  node.hidden = !at;
  if (!at) return;
  node.style.left = `${at.left}px`;
  node.style.top = `${at.top}px`;
}
