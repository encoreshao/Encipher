// @vitest-environment jsdom
// @vitest-environment-options {"url": "https://example.com/login"}
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { beforeEach, describe, expect, it } from "vitest";
import { detectFields } from "./detect";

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
});
