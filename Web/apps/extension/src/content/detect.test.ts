// @vitest-environment jsdom
// @vitest-environment-options {"url": "https://example.com/login"}
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { beforeEach, describe, expect, it } from "vitest";
import { detectFields, isUsable } from "./detect";

const kinds = (name: string) => {
  document.body.innerHTML = readFileSync(join(process.cwd(), "src/content/fixtures", `${name}.html`), "utf8");
  return detectFields(document).map((f) => f.kind);
};

describe("detectFields", () => {
  beforeEach(() => {
    document.body.innerHTML = "";
  });

  it("detects a login form even with autocomplete=off", () => {
    expect(kinds("login")).toEqual(["username", "password"]);
  });
  it("detects a lone username on a two-step first page", () => {
    expect(kinds("two-step-username")).toEqual(["username"]);
  });
  it("detects a lone password on a two-step second page", () => {
    expect(kinds("two-step-password")).toEqual(["password"]);
  });
  it("detects sign-up fields as new passwords", () => {
    expect(kinds("signup")).toEqual(["username", "newPassword", "newPassword"]);
  });
  it("treats the first of three passwords as the current one", () => {
    expect(kinds("change-password")).toEqual(["password", "newPassword", "newPassword"]);
  });
  it("detects a single one-time-code field", () => {
    expect(kinds("otp-single")).toEqual(["otp"]);
  });
  it("reports every box of a split one-time code", () => {
    expect(kinds("otp-split-6")).toEqual(Array(6).fill("otp"));
  });
  it("ignores search forms", () => {
    expect(kinds("search-form-negative")).toEqual([]);
  });
  it("ignores newsletter and promo fields", () => {
    expect(kinds("newsletter-negative")).toEqual([]);
  });
  it("ignores hidden, disabled, read-only and invisible fields", () => {
    expect(kinds("hidden-fields-negative")).toEqual([]);
  });
  it("finds a field added after an earlier call", () => {
    document.body.innerHTML = `<form><input name="email" type="email"></form>`;
    expect(detectFields(document)).toHaveLength(1);
    document.querySelector("form")!.insertAdjacentHTML("beforeend", `<input name="pw" type="password">`);
    expect(detectFields(document).map((f) => f.kind)).toEqual(["username", "password"]);
  });
  it("finds a field once its hidden container is shown", () => {
    document.body.innerHTML = `<form><div hidden><input name="pw" type="password"></div></form>`;
    expect(detectFields(document)).toEqual([]);
    document.querySelector("div")!.removeAttribute("hidden");
    expect(detectFields(document).map((f) => f.kind)).toEqual(["password"]);
  });

  it("does not treat postal codes as one-time codes", () => {
    document.body.innerHTML = `<form><label>Zip code <input name="zip" type="text" maxlength="5"></label></form>`;
    expect(detectFields(document)).toEqual([]);
  });
  it("accepts an unbounded numeric field only on a strong keyword", () => {
    document.body.innerHTML = `<form><input name="otp" type="number"><input name="code" type="number"></form>`;
    expect(detectFields(document).map((f) => f.element.name)).toEqual(["otp"]);
  });
});

describe("isUsable with checkVisibility", () => {
  const stub = (width: number, height: number, rects: number) => {
    document.body.innerHTML = `<input id="f" type="text">`;
    const el = document.getElementById("f") as HTMLInputElement;
    Object.assign(el, { checkVisibility: () => true });
    Object.defineProperty(el, "offsetWidth", { value: width });
    Object.defineProperty(el, "offsetHeight", { value: height });
    el.getClientRects = () => ({ length: rects }) as DOMRectList;
    return el;
  };
  it("rejects a zero-size field and accepts a sized one", () => {
    expect(isUsable(stub(0, 0, 0))).toBe(false);
    expect(isUsable(stub(100, 20, 1))).toBe(true);
  });
});
