// @vitest-environment jsdom
// @vitest-environment-options {"url": "https://example.com/login"}
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { beforeEach, describe, expect, it } from "vitest";
import { fillFields, fillNewPassword, fillOTP } from "./fill";

const origin = "https://example.com";
const field = (id: string) => document.getElementById(id) as HTMLInputElement;

describe("fillFields", () => {
  beforeEach(() => {
    document.body.innerHTML = "";
  });

  it("fills the username and password of a login form", () => {
    document.body.innerHTML = `<form><input id="u" type="email"><input id="p" type="password"></form>`;
    expect(fillFields({ username: "jane", password: "pw" }, origin)).toBe(true);
    expect(field("u").value).toBe("jane");
    expect(field("p").value).toBe("pw");
  });

  it("refusesWhenTheOriginChanged", () => {
    document.body.innerHTML = `<input id="p" type="password">`;
    expect(fillFields({ password: "pw" }, "https://other.example")).toBe(false);
    expect(field("p").value).toBe("");
  });

  it("skips hidden fields", () => {
    document.body.innerHTML = `<input id="trap" type="text" style="display:none"><input id="u" type="text"><input id="p" type="password">`;
    fillFields({ username: "jane", password: "pw" }, origin);
    expect(field("trap").value).toBe("");
    expect(field("u").value).toBe("jane");
  });

  it("fills just the username on the first step of a two-step login", () => {
    document.body.innerHTML = `<input id="u" type="email">`;
    expect(fillFields({ username: "jane", password: "pw" }, origin)).toBe(true);
    expect(field("u").value).toBe("jane");
  });

  it("prefers a field marked autocomplete=username over an earlier search box", () => {
    document.body.innerHTML = `<input id="search" type="text"><input id="u" type="text" autocomplete="username"><input id="p" type="password">`;
    fillFields({ username: "jane", password: "pw" }, origin);
    expect(field("search").value).toBe("");
    expect(field("u").value).toBe("jane");
  });

  it("fills a one-time code field and tells the page", () => {
    document.body.innerHTML = `<input id="c" type="text" autocomplete="one-time-code">`;
    let events = 0;
    field("c").addEventListener("input", () => events++);
    expect(fillFields({ totp: "123456" }, origin)).toBe(true);
    expect(field("c").value).toBe("123456");
    expect(events).toBe(1);
  });

  it("reports nothing filled on a page without fields", () => {
    document.body.innerHTML = `<p>Hello</p>`;
    expect(fillFields({ username: "jane", password: "pw" }, origin)).toBe(false);
  });
});

describe("fillFields in a scope", () => {
  it("fills only the form the menu was opened from", () => {
    document.body.innerHTML = `<form id="up"><input id="nu" type="email"><input id="np" type="password"></form><form id="in"><input id="u" type="email"><input id="p" type="password"></form>`;
    expect(fillFields({ username: "jane", password: "pw" }, origin, document.getElementById("in") as HTMLFormElement)).toBe(true);
    expect([field("nu").value, field("np").value, field("u").value, field("p").value]).toEqual(["", "", "jane", "pw"]);
  });
});

describe("fillOTP", () => {
  const boxes = () => Array.from(document.querySelectorAll("input"));

  it("fills a single code field", () => {
    document.body.innerHTML = `<input id="c" autocomplete="one-time-code">`;
    expect(fillOTP("123456", origin, boxes())).toBe(true);
    expect(field("c").value).toBe("123456");
  });

  it("puts one digit in each box of a split code", () => {
    document.body.innerHTML = Array.from({ length: 6 }, (_, i) => `<input maxlength="1" id="d${i}">`).join("");
    expect(fillOTP("123456", origin, boxes())).toBe(true);
    expect(boxes().map((b) => b.value).join("")).toBe("123456");
  });

  it("refuses when the origin changed", () => {
    document.body.innerHTML = `<input id="c" autocomplete="one-time-code">`;
    expect(fillOTP("123456", "https://other.example", boxes())).toBe(false);
    expect(field("c").value).toBe("");
  });
});

describe("fillNewPassword", () => {
  const load = (name: string) => {
    document.body.innerHTML = readFileSync(join(process.cwd(), "src/content/fixtures", `${name}.html`), "utf8");
    return document.querySelector("form") as HTMLFormElement;
  };
  const named = (name: string) => (document.querySelector(`[name=${name}]`) as HTMLInputElement).value;

  it("fills the new password and its confirm field, not the email", () => {
    expect(fillNewPassword("Gen3rated!", origin, load("signup"))).toBe(true);
    expect([named("email"), named("password"), named("password_confirmation")]).toEqual(["", "Gen3rated!", "Gen3rated!"]);
  });

  it("leaves the current password of a change-password form alone", () => {
    expect(fillNewPassword("Gen3rated!", origin, load("change-password"))).toBe(true);
    expect([named("current"), named("next"), named("again")]).toEqual(["", "Gen3rated!", "Gen3rated!"]);
  });

  it("fills a field marked new-password even when it is the only one", () => {
    document.body.innerHTML = `<form><input id="u" type="email"><input id="p" type="password" autocomplete="new-password"></form>`;
    expect(fillNewPassword("Gen3rated!", origin, document.body)).toBe(true);
    expect([field("u").value, field("p").value]).toEqual(["", "Gen3rated!"]);
  });

  it("never fills a sign-in password", () => {
    document.body.innerHTML = `<form><input id="u" type="email"><input id="p" type="password" autocomplete="current-password"></form>`;
    expect(fillNewPassword("Gen3rated!", origin, document.body)).toBe(false);
    expect(field("p").value).toBe("");
  });

  it("stays inside the scope and refuses another origin", () => {
    document.body.innerHTML = `<form id="a"><input id="a1" type="password" autocomplete="new-password"></form><form id="b"><input id="b1" type="password" autocomplete="new-password"></form>`;
    expect(fillNewPassword("Gen3rated!", "https://other.example", document.getElementById("b") as HTMLFormElement)).toBe(false);
    expect(fillNewPassword("Gen3rated!", origin, document.getElementById("b") as HTMLFormElement)).toBe(true);
    expect([field("a1").value, field("b1").value]).toEqual(["", "Gen3rated!"]);
  });
});
