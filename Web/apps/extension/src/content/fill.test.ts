// @vitest-environment jsdom
// @vitest-environment-options {"url": "https://example.com/login"}
import { beforeEach, describe, expect, it } from "vitest";
import { fillFields, fillOTP } from "./fill";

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
