/** Injected with chrome.scripting, which serialises the function: it must not use anything outside its own body. */
export function fillFields(values: { username?: string; password?: string; totp?: string }, expectedOrigin: string): boolean {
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

  const inputs = Array.from(document.querySelectorAll("input")).filter(usable);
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
