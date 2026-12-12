// @vitest-environment jsdom
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

const states: unknown[] = [];
const sent: string[] = [];

beforeEach(async () => {
  vi.useFakeTimers();
  vi.resetModules();
  states.length = 0;
  sent.length = 0;
  document.body.innerHTML = '<main id="root"></main>';
  vi.stubGlobal("chrome", {
    runtime: {
      sendMessage: async (m: { kind: string }) => {
        sent.push(m.kind);
        return m.kind === "state" ? (states.shift() ?? { kind: "unpaired" }) : { kind: "unpaired" };
      },
    },
    commands: { getAll: async () => [] },
  });
  await import("./welcome");
  await vi.advanceTimersByTimeAsync(0);
});

afterEach(() => {
  vi.useRealTimers();
  vi.unstubAllGlobals();
});

describe("welcome", () => {
  it("stops retrying after two minutes and offers Try Again", async () => {
    states.push({ kind: "notConnected" });
    await vi.advanceTimersByTimeAsync(1000);
    const link = document.querySelector<HTMLAnchorElement>("a.primary")!;
    link.addEventListener("click", (event) => event.preventDefault());
    link.click();
    await vi.advanceTimersByTimeAsync(10_000);
    expect(sent.filter((k) => k === "pair").length).toBeGreaterThan(2);
    await vi.advanceTimersByTimeAsync(120_000);
    expect(document.body.textContent).toContain("Encipher didn't finish setting up.");
    expect(document.querySelector("button")?.textContent).toBe("Try Again");
    const pairs = sent.filter((k) => k === "pair").length;
    await vi.advanceTimersByTimeAsync(10_000);
    expect(sent.filter((k) => k === "pair").length).toBe(pairs);
  });
});

describe("welcome ready view", () => {
  it("refreshes the toolbar once and stops polling", async () => {
    states.push({ kind: "ready" });
    await vi.advanceTimersByTimeAsync(1000);
    await vi.advanceTimersByTimeAsync(10_000);
    expect(sent.filter((k) => k === "refreshToolbar").length).toBe(1);
    const count = sent.length;
    await vi.advanceTimersByTimeAsync(10_000);
    expect(sent.length).toBe(count);
  });
});
