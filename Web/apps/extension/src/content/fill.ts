import { detectFields } from "./detect";

/** Injected with chrome.scripting, which serialises the function: it must not use anything outside its own body. */
export function fillFields(values: { username?: string; password?: string; totp?: string }, expectedOrigin: string, scope: ParentNode = document): boolean {
  if (location.origin !== expectedOrigin) return false;

  const usable = (input: HTMLInputElement) => {
    if (input.disabled || input.readOnly || input.type === "hidden") return false;
    const style = getComputedStyle(input);
    return style.display !== "none" && style.visibility !== "hidden";
  };
  const autocomplete = (input: HTMLInputElement) => (input.getAttribute("autocomplete") ?? "").toLowerCase();
  const textual = (input: HTMLInputElement) => ["text", "email", "tel"].includes(input.type) && autocomplete(input) !== "one-time-code";
  const set = (input: HTMLInputElement, value: string) => {
    input.focus();
    // Frameworks like React track the value through the prototype setter.
    const setter = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value")?.set;
    if (setter) setter.call(input, value);
    else input.value = value;
    input.dispatchEvent(new Event("input", { bubbles: true }));
    input.dispatchEvent(new Event("change", { bubbles: true }));
  };

  const inputs = Array.from(scope.querySelectorAll("input")).filter(usable);
  let filled = false;

  const password =
    inputs.find((input) => input.type === "password" && autocomplete(input) !== "new-password") ??
    inputs.find((input) => input.type === "password");
  if (password && values.password !== undefined) {
    set(password, values.password);
    filled = true;
  }

  const username =
    inputs.find((input) => autocomplete(input) === "username") ??
    (password ? inputs.slice(0, inputs.indexOf(password)).filter(textual).pop() : inputs.find(textual));
  if (username && values.username !== undefined) {
    set(username, values.username);
    filled = true;
  }

  const code = inputs.find((input) => autocomplete(input) === "one-time-code");
  if (code && values.totp !== undefined) {
    set(code, values.totp);
    filled = true;
  }
  return filled;
}

function set(input: HTMLInputElement, value: string) {
  input.focus();
  const setter = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value")?.set;
  if (setter) setter.call(input, value);
  else input.value = value;
  input.dispatchEvent(new Event("input", { bubbles: true }));
  input.dispatchEvent(new Event("change", { bubbles: true }));
}

export function fillNewPassword(password: string, expectedOrigin: string, scope: ParentNode): boolean {
  if (location.origin !== expectedOrigin || !password) return false;
  const fields = detectFields(scope).filter((f) => f.kind === "newPassword");
  fields.forEach((f) => set(f.element, password));
  return fields.length > 0;
}

export function fillOTP(code: string, expectedOrigin: string, fields: HTMLInputElement[]): boolean {
  if (location.origin !== expectedOrigin || !code || !fields.length) return false;
  const split = fields.length > 1 && fields.every((field) => field.maxLength === 1);
  if (split) fields.slice(0, code.length).forEach((field, index) => set(field, code[index]));
  else set(fields[0], code);
  return true;
}
