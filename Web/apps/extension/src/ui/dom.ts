import type { BridgeItem } from "../bridge/protocol";
import { vaultColor } from "./palette";

export function el<K extends keyof HTMLElementTagNameMap>(tag: K, className?: string, text?: string): HTMLElementTagNameMap[K] {
  const node = document.createElement(tag);
  if (className) node.className = className;
  if (text !== undefined) node.textContent = text;
  return node;
}

function faviconURL(url: string): string {
  const page = url.includes("://") ? url : `https://${url}`;
  return chrome.runtime.getURL(`/_favicon/?pageUrl=${encodeURIComponent(page)}&size=32`);
}

export function itemSummary(item: BridgeItem, title = item.title): [HTMLElement, HTMLElement] {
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
  text.append(el("div", "title", title), meta);
  return [tile, text];
}
