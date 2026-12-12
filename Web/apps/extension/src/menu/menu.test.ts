// @vitest-environment jsdom
// @vitest-environment-options {"url": "https://extension.invalid/menu.html#token-1"}
import { beforeEach, describe, expect, it, vi } from "vitest";

const item = { itemID: "a", vaultID: "v", vaultName: "Personal", vaultColorIndex: 0, title: "Example", username: "jane", hasTOTP: false };

async function render(canSuggest: boolean, items = [item]) {
  const sendMessage = vi.fn(async (message: { kind: string }) =>
    message.kind === "menuItems" ? { state: "ready", host: "example.com", fieldKind: canSuggest ? "newPassword" : "password", items, canSuggest } : { ok: true },
  );
  vi.stubGlobal("chrome", { runtime: { sendMessage, getURL: (path: string) => path } });
  document.body.innerHTML = `<main id="root"></main>`;
  vi.resetModules();
  await import("./menu");
  await vi.waitFor(() => expect(document.querySelector("li.item")).not.toBeNull());
  return { sendMessage, titles: () => Array.from(document.querySelectorAll("li.item .title")).map((t) => t.textContent) };
}

describe("menu rows", () => {
  beforeEach(() => vi.unstubAllGlobals());

  it("puts Use suggested password first in a new-password field", async () => {
    const { titles } = await render(true);
    expect(titles()).toEqual(["Use suggested password", "Example"]);
    expect(document.querySelector("li.item .meta")?.textContent).toBe("Strong password, saved in generator history");
  });

  it("offers it even with no saved logins", async () => {
    const { titles } = await render(true, []);
    expect(titles()).toEqual(["Use suggested password"]);
  });

  it("leaves it out elsewhere", async () => {
    const { titles } = await render(false);
    expect(titles()).toEqual(["Example"]);
  });

  it("ignores a scripted click on the row", async () => {
    const { sendMessage } = await render(true);
    (document.querySelector("li.item") as HTMLElement).click();
    await Promise.resolve();
    expect(sendMessage.mock.calls.map(([m]) => m.kind)).not.toContain("menuSuggest");
  });
});
