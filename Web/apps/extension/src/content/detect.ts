export type FieldKind = "username" | "password" | "newPassword" | "otp";
export interface DetectedField {
  element: HTMLInputElement;
  kind: FieldKind;
}

const EXCLUDED = /search|query|q$|coupon|promo|captcha|newsletter|subscribe/i;
const NEW_PASSWORD = /new|confirm|repeat|retype|create|signup|register/i;
const OTP = /otp|one.?time|2fa|mfa|totp|verification|security.?code|auth.?code|\bcode\b/i;
const USERNAME = /user|login|email|e-mail|account|identifier|phone/i;
const NEXT = /next|continue|sign.?in|log.?in/i;
const NOT_OTP = /zip|postal|post.?code/i;
const STRONG_OTP = /otp|one.?time|2fa|mfa|totp|verification/i;
const TEXTUAL = new Set(["", "text", "email", "tel", "number", "password"]);

export function isUsable(el: HTMLInputElement): boolean {
  return el.type !== "hidden" && !el.disabled && !el.readOnly && isShown(el);
}

export function isShown(el: HTMLInputElement): boolean {
  if (typeof el.checkVisibility === "function") {
    return (
      el.checkVisibility({ checkOpacity: true, checkVisibilityCSS: true }) &&
      el.getClientRects().length > 0 &&
      el.offsetWidth > 0 &&
      el.offsetHeight > 0
    );
  }
  if (getComputedStyle(el).visibility === "hidden") return false;
  for (let node: Element | null = el; node; node = node.parentElement) {
    if (node.hasAttribute("hidden") || getComputedStyle(node).display === "none") return false;
  }
  return true;
}

function labelText(el: HTMLInputElement): string {
  const doc = el.ownerDocument;
  const referenced = (el.getAttribute("aria-labelledby") ?? "")
    .split(/\s+/)
    .map((id) => doc.getElementById(id)?.textContent ?? "");
  const labels = Array.from(el.labels ?? []).map((l) => l.textContent ?? "");
  return [el.getAttribute("aria-label") ?? "", ...referenced, ...labels].join(" ");
}

function hints(el: HTMLInputElement): string {
  return [el.name, el.id, labelText(el), el.placeholder].join(" ");
}

function submitsToNextStep(form: HTMLFormElement): boolean {
  const controls = form.querySelectorAll<HTMLElement>("button, input[type=submit]");
  return Array.from(controls).some((c) => NEXT.test(c instanceof HTMLInputElement ? c.value : (c.textContent ?? "")));
}

function classify(el: HTMLInputElement, root: ParentNode, passwordsIn: (scope: ParentNode) => HTMLInputElement[]): FieldKind | null {
  const type = el.type;
  if (type === "search" || !TEXTUAL.has(type)) return null;
  if (el.closest("[role=search]") || EXCLUDED.test(`${el.name} ${el.id}`) || !isUsable(el)) return null;

  const tokens = (el.getAttribute("autocomplete") ?? "").toLowerCase().split(/\s+/);
  if (tokens.includes("username") || tokens.includes("email")) return "username";
  if (tokens.includes("current-password")) return "password";
  if (tokens.includes("new-password")) return "newPassword";
  if (tokens.includes("one-time-code")) return "otp";

  if (type === "password") {
    const passwords = passwordsIn(el.form ?? root);
    const isNew = passwords.length >= 2 && !(passwords.length === 3 && passwords[0] === el);
    return isNew || NEW_PASSWORD.test(hints(el)) ? "newPassword" : "password";
  }

  const text = hints(el);
  const maxLength = el.maxLength;
  const sized = maxLength === 1 || (maxLength >= 4 && maxLength <= 8);
  const numeric = el.inputMode === "numeric" || type === "number";
  const otpType = numeric || type === "" || type === "text" || type === "tel";
  const otpShape = sized || (maxLength < 0 && numeric && STRONG_OTP.test(text));
  if (otpType && otpShape && OTP.test(text) && !NOT_OTP.test(text)) return "otp";

  if (type === "email") return "username";
  if (type === "text" || type === "tel") {
    if (!USERNAME.test(text)) return null;
    if (passwordsIn(el.form ?? root).length > 0) return "username";
    const form = el.form;
    const peers = form ? Array.from(form.querySelectorAll("input")).filter((i) => i.type !== "hidden") : [];
    if (form && peers.length === 1 && submitsToNextStep(form)) return "username";
  }
  return null;
}

export function detectFields(root: ParentNode): DetectedField[] {
  const found: DetectedField[] = [];
  const usablePasswords = new Map<ParentNode, HTMLInputElement[]>();
  const passwordsIn = (scope: ParentNode) => {
    let list = usablePasswords.get(scope);
    if (!list) usablePasswords.set(scope, (list = Array.from(scope.querySelectorAll<HTMLInputElement>("input[type=password]")).filter(isUsable)));
    return list;
  };
  for (const element of Array.from(root.querySelectorAll("input"))) {
    const kind = classify(element, root, passwordsIn);
    if (kind) found.push({ element, kind });
  }
  return found;
}
