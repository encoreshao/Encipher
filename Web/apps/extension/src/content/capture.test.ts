// @vitest-environment jsdom
// @vitest-environment-options {"url": "https://example.com/login"}
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { describe, expect, it } from "vitest";
import { isSubmitLike, passwordGone, pickCredentials } from "./capture";

const load = (name: string, values: Record<string, string>) => {
  document.body.innerHTML = readFileSync(join(process.cwd(), "src/content/fixtures", `${name}.html`), "utf8");
  for (const [field, value] of Object.entries(values)) (document.querySelector(`[name=${field}]`) as HTMLInputElement).value = value;
  return document.querySelector("form") as HTMLFormElement;
};
const pick = (form: ParentNode, recent?: string) => {
  const found = pickCredentials(form, recent);
  return found && { username: found.username, password: found.password };
};

describe("pickCredentials", () => {
  it("takes the username and password of a sign-in form", () => {
    expect(pick(load("login", { login: "alice", pass: "hunter2" }))).toEqual({ username: "alice", password: "hunter2" });
  });

  it("takes the new password of a sign-up form with a confirm field", () => {
    expect(pick(load("signup", { email: "a@example.com", password: "s3cret!", password_confirmation: "s3cret!" }))).toEqual({ username: "a@example.com", password: "s3cret!" });
  });

  it("takes the new password, not the current one, of a change-password form", () => {
    expect(pick(load("change-password", { current: "old", next: "brand-new", again: "brand-new" }), "alice")).toEqual({ username: "alice", password: "brand-new" });
  });

  it("falls back to the recent username, then to none, when the form has no username", () => {
    const form = load("signup-no-username", { password: "s3cret!", confirm: "s3cret!" });
    expect(pick(form, "bob@example.com")).toEqual({ username: "bob@example.com", password: "s3cret!" });
    expect(pick(form)).toEqual({ username: "", password: "s3cret!" });
  });

  it("uses the nearest username before the password, not one after it", () => {
    document.body.innerHTML = `<form><input name="email" type="email" value="first@example.com"><input name="user" autocomplete="username" value="second"><input type="password" value="pw"><input name="backup" type="email" value="late@example.com"></form>`;
    expect(pick(document.body)).toEqual({ username: "second", password: "pw" });
  });

  it("returns null without a non-empty password", () => {
    expect(pickCredentials(load("login", { login: "alice" }))).toBeNull();
    expect(pickCredentials(load("change-password", { current: "old" }))).toEqual(expect.objectContaining({ password: "old" }));
  });

  it("reports which field held the password", () => {
    load("change-password", { current: "old", next: "new", again: "new" });
    expect(pickCredentials(document.body)?.field.name).toBe("again");
  });
});

describe("isSubmitLike", () => {
  it("accepts submit buttons and sign-in style buttons", () => {
    document.body.innerHTML = `<button type="submit">Go</button><input type="submit" value="Go"><button type="button">Log in</button><div role="button">Continue</div><button type="button">Show password</button><a>Sign up</a>`;
    const [submit, input, login, role, show, link] = Array.from(document.body.children);
    expect([submit, input, login, role, show, link].map(isSubmitLike)).toEqual([true, true, true, true, false, false]);
  });
});

describe("passwordGone", () => {
  it("is true once the field is removed or hidden, false while it stays", () => {
    document.body.innerHTML = `<form><input type="password" value="x"></form>`;
    const field = document.querySelector("input") as HTMLInputElement;
    expect(passwordGone(field)).toBe(false);
    field.style.display = "none";
    expect(passwordGone(field)).toBe(true);
    field.style.display = "";
    field.remove();
    expect(passwordGone(field)).toBe(true);
  });

  it("stays false while a page disables or locks its fields during sign-in", () => {
    document.body.innerHTML = `<form><input name="user" value="alice"><input type="password" value="x"><button>Sign in</button></form>`;
    const form = document.querySelector("form") as HTMLFormElement;
    const field = form.querySelector("input[type=password]") as HTMLInputElement;
    form.addEventListener("submit", (event) => {
      event.preventDefault();
      for (const input of Array.from(form.querySelectorAll("input"))) input.disabled = true;
      field.readOnly = true;
    });
    form.requestSubmit();
    expect(field.disabled).toBe(true);
    expect(passwordGone(field)).toBe(false);
  });
});
