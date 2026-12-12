import { detectFields, isShown } from "./detect";

const SUBMIT_TEXT = /sign ?in|log ?in|sign ?up|register|continue|next|save|create|change|update/i;

export function pickCredentials(form: ParentNode, recentUsername?: string): { username: string; password: string; field: HTMLInputElement } | null {
  const found = detectFields(form).filter((f) => f.kind !== "otp");
  const filled = (kind: string) => found.filter((f) => f.kind === kind && f.element.value);
  const field = (filled("newPassword").at(-1) ?? filled("password").at(-1))?.element;
  if (!field) return null;
  const before = found.filter((f) => f.kind === "username" && f.element.value && f.element.compareDocumentPosition(field) & Node.DOCUMENT_POSITION_FOLLOWING);
  return { username: before.at(-1)?.element.value ?? recentUsername ?? "", password: field.value, field };
}

export function isSubmitLike(el: Element): boolean {
  if (el instanceof HTMLInputElement) return el.type === "submit";
  if (el instanceof HTMLButtonElement && el.type === "submit") return true;
  if (!(el instanceof HTMLButtonElement) && el.getAttribute("role") !== "button") return false;
  return SUBMIT_TEXT.test(el.textContent ?? "");
}

export const submitScope = (el: Element): ParentNode => (el as HTMLInputElement).form ?? el.closest("form, [role=form], dialog") ?? el.ownerDocument;

// Pages often disable their fields while a sign-in is in flight; that isn't the login going away.
export const passwordGone = (field: HTMLInputElement): boolean => !field.isConnected || !isShown(field);
