// @vitest-environment jsdom
// @vitest-environment-options {"url": "https://extension.invalid/savebar.html#token-1"}
import { beforeAll, describe, expect, it, vi } from "vitest";

const sendMessage = vi.fn(async (message: { kind: string }) =>
  message.kind === "barState" ? { locked: false, action: "save", host: "example.com", username: "alice", vaults: [] } : { ok: true },
);

beforeAll(async () => {
  vi.stubGlobal("chrome", { runtime: { sendMessage } });
  document.body.innerHTML = `<main id="root" role="dialog" aria-labelledby="title"></main>`;
  await import("./savebar");
  await vi.waitFor(() => expect(document.querySelector("h1")?.textContent).toBe("Save login for example.com?"));
});

const buttonNamed = (name: string) => Array.from(document.querySelectorAll("button")).find((b) => b.textContent === name) as HTMLButtonElement;

describe("save bar", () => {
  it("shows the save offer with the username and the three choices", () => {
    expect(document.querySelector(".head p")?.textContent).toBe("alice");
    expect(Array.from(document.querySelectorAll("button")).map((b) => b.textContent)).toEqual(["Never for this site", "Not now", "Save"]);
    expect(document.querySelector("select")).toBeNull();
  });

  it("is a labelled dialog that leaves focus with the page", () => {
    const main = document.getElementById("root") as HTMLElement;
    expect(main.getAttribute("role")).toBe("dialog");
    expect(document.getElementById(main.getAttribute("aria-labelledby") as string)?.textContent).toBe("Save login for example.com?");
    expect(document.activeElement).toBe(document.body);
  });

  it("sizes itself through the background, never by posting to the page", () => {
    expect(sendMessage).toHaveBeenCalledWith({ kind: "barResize", token: "token-1", height: expect.any(Number) });
  });

  it("ignores a scripted click or Return on Save", async () => {
    buttonNamed("Save").click();
    buttonNamed("Save").dispatchEvent(new KeyboardEvent("keydown", { key: "Enter", bubbles: true }));
    buttonNamed("Never for this site").click();
    await Promise.resolve();
    expect(sendMessage.mock.calls.map(([m]) => m.kind).filter((kind) => kind !== "barResize")).toEqual(["barState"]);
  });
});
