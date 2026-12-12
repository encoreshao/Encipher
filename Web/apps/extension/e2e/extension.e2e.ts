import { chromium, expect, test, type BrowserContext, type Frame, type Locator, type Page, type Worker } from "@playwright/test";
import { build } from "esbuild";
import { createHash } from "node:crypto";
import { chmodSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { createServer, type Server } from "node:http";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";

const root = resolve(import.meta.dirname, "..");
const extensionPath = join(root, "dist/chromium");
const extensionID = [...createHash("sha256").update(Buffer.from(readFileSync(join(root, "manifest-key.txt"), "utf8").trim(), "base64")).digest("hex").slice(0, 32)]
  .map((c) => String.fromCharCode(97 + parseInt(c, 16)))
  .join("");

let profile: string;
let context: BrowserContext;
let worker: Worker;
let server: Server;
let base: string;

const requests = () =>
  readFileSync(join(profile, "requests.log"), "utf8")
    .split("\n")
    .filter(Boolean)
    .map((line) => JSON.parse(line) as { type: string; origin?: string; username?: string; password?: string; itemID?: string });

async function installHost() {
  const bundle = join(profile, "stub-host.mjs");
  await build({ entryPoints: [join(root, "e2e/stub-host.mjs")], bundle: true, format: "esm", platform: "node", outfile: bundle, logLevel: "warning" });
  const wrapper = join(profile, "stub-host.sh");
  writeFileSync(wrapper, `#!/bin/sh\nexec "${process.execPath}" "${bundle}" "${join(profile, "pairing.json")}" "${join(profile, "requests.log")}"\n`);
  chmodSync(wrapper, 0o755);
  writeFileSync(join(profile, "requests.log"), "");
  mkdirSync(join(profile, "NativeMessagingHosts"));
  const manifest = { name: "com.ekohe.encipher", description: "Encipher stub host", path: wrapper, type: "stdio", allowed_origins: [`chrome-extension://${extensionID}/`] };
  writeFileSync(join(profile, "NativeMessagingHosts/com.ekohe.encipher.json"), JSON.stringify(manifest));
}

function serveFixtures(): Promise<string> {
  server = createServer((request, response) => {
    const name = new URL(request.url ?? "/", "http://x").pathname.replace(/^\//, "");
    if (!/^[a-z-]+\.html$/.test(name)) return void response.writeHead(404).end();
    response.writeHead(200, { "content-type": "text/html" }).end(readFileSync(join(root, "e2e/fixtures", name)));
  });
  return new Promise((done) => server.listen(0, "127.0.0.1", () => done(`http://127.0.0.1:${(server.address() as { port: number }).port}`)));
}

async function menuFrame(page: Page): Promise<Frame> {
  await expect.poll(() => page.frames().some((f) => f.url().startsWith(`chrome-extension://${extensionID}/menu.html`))).toBe(true);
  return page.frames().find((f) => f.url().startsWith(`chrome-extension://${extensionID}/menu.html`)) as Frame;
}

async function stillClick(target: Locator) {
  await target.hover();
  await target.page().waitForTimeout(600);
  await target.click();
}

const pickFirst = (menu: Frame) => stillClick(menu.locator("li.item").first());

const isBar = (f: Frame) => f.url().startsWith(`chrome-extension://${extensionID}/savebar.html`);

async function saveBar(page: Page): Promise<Frame> {
  await expect.poll(() => page.frames().some(isBar)).toBe(true);
  return page.frames().find(isBar) as Frame;
}

async function expectNoBar(page: Page, after: number) {
  await expect.poll(() => requests().slice(after).some((r) => r.type === "saveCheck")).toBe(true);
  await page.waitForTimeout(3_000);
  expect(page.frames().some(isBar)).toBe(false);
}

async function signIn(page: Page, username: string, password: string) {
  await page.goto(`${base}/login.html`);
  await page.locator("#username").fill(username);
  await page.locator("#password").fill(password);
  await page.getByRole("button", { name: "Sign in" }).click();
}

test.describe.configure({ mode: "serial" });

test.beforeAll(async () => {
  profile = mkdtempSync(join(tmpdir(), "encipher-e2e-"));
  await installHost();
  base = await serveFixtures();
  context = await chromium.launchPersistentContext(profile, {
    channel: "chromium",
    headless: process.env.HEADED !== "1",
    args: [`--disable-extensions-except=${extensionPath}`, `--load-extension=${extensionPath}`],
  });
  // Chromium quits when its last tab closes, and the popup closes itself.
  await context.newPage();
  worker = context.serviceWorkers()[0] ?? (await context.waitForEvent("serviceworker"));
  expect(new URL(worker.url()).host).toBe(extensionID);
});

test.afterAll(async () => {
  await context?.close();
  server?.close();
  rmSync(profile, { recursive: true, force: true });
});

test("pairs through the welcome page against the stub host", async () => {
  const welcome = await context.newPage();
  await welcome.goto(`chrome-extension://${extensionID}/welcome.html`);
  await welcome.getByRole("button", { name: "Connect to Encipher" }).click();
  await expect(welcome.locator(".words")).toHaveText(/^\S+ \S+ \S+ \S+$/);
  await expect(welcome.getByRole("heading", { name: "You're all set" })).toBeVisible();
  expect(await worker.evaluate(() => chrome.storage.local.get("pairID"))).toHaveProperty("pairID");
  await welcome.close();
});

test("inline menu lists the stub login and a pick fills both fields", async () => {
  const page = await context.newPage();
  await page.goto(`${base}/login.html`);
  await page.locator("#username").click();
  const menu = await menuFrame(page);
  await expect(menu.locator("li.item")).toHaveCount(1);
  await expect(menu.locator("li.item .title")).toHaveText("Stub Login");
  await pickFirst(menu);
  await expect(page.locator("#username")).toHaveValue("alice@example.com");
  await expect(page.locator("#password")).toHaveValue("correct horse battery staple");
  await page.close();
});

test("an early click shows a hint and a second click after 400 ms fills", async () => {
  const page = await context.newPage();
  await page.goto(`${base}/login.html`);
  await page.locator("#username").click();
  const menu = await menuFrame(page);
  const row = menu.locator("li.item").first();
  await row.click();
  await expect(row.locator(".early")).toHaveText("Click again to fill");
  await expect(row.locator(".early")).toBeVisible();
  await expect(page.locator("#password")).toHaveValue("");
  await page.waitForTimeout(450);
  await row.click();
  await expect(page.locator("#password")).toHaveValue("correct horse battery staple");
  await page.close();
});

test("clicking an autofocused field or its label opens the menu, script focus does not", async () => {
  const page = await context.newPage();
  await page.goto(`${base}/autofocus.html`);
  await expect(page.locator("#username")).toBeFocused();
  await page.waitForTimeout(300);
  expect(page.frames().some((f) => f.url().includes("menu.html"))).toBe(false);
  await page.locator("#username").click();
  await menuFrame(page);
  await page.keyboard.press("Escape");
  await expect.poll(() => page.frames().some((f) => f.url().includes("menu.html"))).toBe(false);
  await page.locator("label[for=password]").click();
  await expect(page.locator("#password")).toBeFocused();
  await menuFrame(page);
  await page.close();
});

test("Return without an arrow key shows a hint instead of filling", async () => {
  const page = await context.newPage();
  await page.goto(`${base}/login.html`);
  await page.locator("#username").click();
  const menu = await menuFrame(page);
  await expect(menu.locator("li.item")).toHaveCount(1);
  await page.keyboard.press("ArrowDown");
  await expect(menu.locator("ul.list")).toBeFocused();
  await page.waitForTimeout(450);
  await page.keyboard.press("Enter");
  await expect(menu.locator("li.item .early")).toHaveText("Press ↓ to choose, then Return");
  await expect(page.locator("#password")).toHaveValue("");
  await page.keyboard.press("ArrowDown");
  await page.keyboard.press("Enter");
  await expect(page.locator("#password")).toHaveValue("correct horse battery staple");
  await page.close();
});

test("with two logins, ↓ then Return fills the first one", async () => {
  writeFileSync(join(profile, "pairing.json.two"), "");
  try {
    const page = await context.newPage();
    await page.goto(`${base}/login.html`);
    await page.locator("#username").click();
    const menu = await menuFrame(page);
    await expect(menu.locator("li.item")).toHaveCount(2);
    await page.keyboard.press("ArrowDown");
    await expect(menu.locator("ul.list")).toBeFocused();
    await expect(menu.locator("li.item[aria-selected=true]")).toHaveCount(0);
    await page.waitForTimeout(450);
    await page.keyboard.press("Enter");
    await expect(menu.locator("li.item").first().locator(".early")).toHaveText("Press ↓ to choose, then Return");
    await page.keyboard.press("ArrowDown");
    await expect(menu.locator("li.item").first()).toHaveAttribute("aria-selected", "true");
    await page.keyboard.press("Enter");
    await expect(page.locator("#username")).toHaveValue("alice@example.com");
    await page.close();
  } finally {
    rmSync(join(profile, "pairing.json.two"));
  }
});

test("a login form shown by a class change opens the menu on click", async () => {
  const page = await context.newPage();
  await page.goto(`${base}/modal.html`);
  await page.waitForTimeout(300);
  await page.locator("#open").click();
  await page.locator("#username").click();
  const menu = await menuFrame(page);
  await expect(menu.locator("li.item")).toHaveCount(1);
  await page.close();
});

test("inline pick still fills at 125% zoom", async () => {
  const page = await context.newPage();
  await page.goto(`${base}/login.html`);
  const url = page.url();
  const ratio = await page.evaluate(() => devicePixelRatio);
  await worker.evaluate(async (url) => {
    const [tab] = await chrome.tabs.query({ url });
    await chrome.tabs.setZoom(tab.id, 1.25);
  }, url);
  await expect.poll(() => page.evaluate(() => devicePixelRatio)).toBeCloseTo(ratio * 1.25);
  await page.locator("#username").click();
  const menu = await menuFrame(page);
  await pickFirst(menu);
  await expect(page.locator("#password")).toHaveValue("correct horse battery staple");
  await page.close();
});

test("a localhost frame inside a 127.0.0.1 page gets its own origin's logins, none", async () => {
  const page = await context.newPage();
  await page.goto(`${base}/frame.html`);
  const frame = page.frameLocator("#login");
  const before = requests().length;
  await frame.locator("#username").click();
  const login = page.frames().find((f) => f.url().startsWith("http://localhost:")) as Frame;
  const menu = await menuFrame(page);
  await expect(menu.getByText(/^No logins for localhost\.$/)).toBeVisible();
  const asked = requests().slice(before);
  const suggested = asked.filter((r) => r.type === "suggestions").map((r) => r.origin);
  expect(suggested).toContain(`http://localhost:${new URL(base).port}`);
  // The only 127.0.0.1 lookup allowed is the toolbar badge for the top page.
  expect(suggested.filter((origin) => origin?.includes("127.0.0.1"))).toEqual(suggested.filter((origin) => origin === `${base}/frame.html`));
  expect(asked.some((r) => r.type === "reveal")).toBe(false);
  await expect(login.locator("#password")).toHaveValue("");
  await page.close();
});

async function openPopup(over: Page): Promise<Page> {
  const popup = await context.newPage();
  // Playwright can't attach to the toolbar popup, so popup.html runs in a tab that sees the login page as the active tab.
  await popup.addInitScript((url) => {
    const query = chrome.tabs.query.bind(chrome.tabs);
    chrome.tabs.query = ((info: chrome.tabs.QueryInfo) => query(info.active && info.currentWindow ? { url } : info)) as typeof chrome.tabs.query;
  }, over.url());
  await popup.goto(`chrome-extension://${extensionID}/popup.html`);
  return popup;
}

test("popup Open in Encipher opens the item link in the current tab", async () => {
  const page = await context.newPage();
  await page.goto(`${base}/login.html`);
  const popup = await openPopup(page);
  await expect(popup.locator("li.item .title")).toHaveText("Stub Login");
  // Headless Chromium has no handler for encipher:, so record where the popup sends the tab.
  await popup.evaluate(() => {
    chrome.tabs.update = (async (tabId: number, props: chrome.tabs.UpdateProperties) => {
      await chrome.storage.session.set({ opened: { tabId, url: props.url } });
    }) as unknown as typeof chrome.tabs.update;
  });
  const tabs = await worker.evaluate(() => chrome.tabs.query({}).then((all) => all.length));
  await popup.locator("li.item").hover();
  const closed = popup.waitForEvent("close");
  await popup.getByRole("button", { name: "Open in Encipher" }).click();
  await closed;
  const loginTab = await worker.evaluate((url) => chrome.tabs.query({ url }).then(([tab]) => tab.id), page.url());
  expect(await worker.evaluate(() => chrome.storage.session.get("opened"))).toEqual({ opened: { tabId: loginTab, url: "encipher://item/6f1c2a4e-8b3d-4c1a-9e2f-0a1b2c3d4e5f" } });
  expect(await worker.evaluate(() => chrome.tabs.query({}).then((all) => all.length))).toBe(tabs - 1);
  await page.close();
});

test("popup Fill fills the login page", async () => {
  const page = await context.newPage();
  await page.goto(`${base}/login.html`);
  const popup = await openPopup(page);
  await popup.locator("li.item").hover();
  await popup.getByRole("button", { name: "Fill", exact: true }).click();
  await expect(page.locator("#username")).toHaveValue("alice@example.com");
  await expect(page.locator("#password")).toHaveValue("correct horse battery staple");
  await page.close();
});

test("signing in with a new password offers to save it, and Save sends it to the app", async () => {
  const page = await context.newPage();
  await page.addInitScript(() => {
    const seen: unknown[] = ((window as unknown as { seen: unknown[] }).seen = []);
    addEventListener("message", (event) => seen.push(event.data));
  });
  await page.goto(`${base}/login.html`);
  await page.locator("#username").fill("carol@example.com");
  await page.locator("#password").fill("a brand new password");
  await page.getByRole("button", { name: "Sign in" }).click();
  await expect.poll(() => page.frames().some((f) => f.url().startsWith(`chrome-extension://${extensionID}/savebar.html`))).toBe(true);
  const bar = page.frames().find((f) => f.url().startsWith(`chrome-extension://${extensionID}/savebar.html`)) as Frame;
  await expect(bar.locator("h1")).toHaveText("Save login for 127.0.0.1?");
  await expect(bar.locator("select option")).toHaveText(["Personal", "Work"]);
  const shots = process.env.SHOTS;
  if (shots) {
    await page.screenshot({ path: join(shots, "savebar-light.png"), clip: { x: 0, y: 0, width: 1280, height: 220 } });
    await page.emulateMedia({ colorScheme: "dark" });
    await page.waitForTimeout(200);
    await page.screenshot({ path: join(shots, "savebar-dark.png"), clip: { x: 0, y: 0, width: 1280, height: 220 } });
    await page.emulateMedia({ colorScheme: "light" });
  }
  const save = bar.getByRole("button", { name: "Save", exact: true });
  await save.hover();
  await page.waitForTimeout(600);
  await save.click();
  await expect(bar.locator("h1")).toHaveText("Saved");
  expect(requests().filter((r) => r.type === "save")).toEqual([expect.objectContaining({ origin: `${base}`, username: "carol@example.com", password: "a brand new password", vaultID: "v1" })]);
  await expect.poll(() => page.frames().some((f) => f.url().includes("savebar.html"))).toBe(false);
  expect(await page.evaluate(() => (window as unknown as { seen: unknown[] }).seen)).toEqual([]);
  await page.close();
});

test("signing up with a suggested password saves the generated password", async () => {
  const page = await context.newPage();
  await page.goto(`${base}/signup.html`);
  await page.locator("#email").fill("dana@example.com");
  await page.locator("#password").click();
  const menu = await menuFrame(page);
  await expect(menu.locator("li.item .title")).toHaveText(["Use suggested password", "Stub Login"]);
  if (process.env.SHOTS) await page.screenshot({ path: join(process.env.SHOTS, "menu-suggest.png"), clip: { x: 0, y: 0, width: 720, height: 200 } });
  await pickFirst(menu);
  await expect(page.locator("#password")).toHaveValue(/^Gen-/);
  const generated = await page.locator("#password").inputValue();
  await expect(page.locator("#confirm")).toHaveValue(generated);
  expect(requests().filter((r) => r.type === "generate")).toEqual([expect.objectContaining({ type: "generate", origin: base })]);
  await page.getByRole("button", { name: "Create account" }).click();
  await page.waitForURL(/done\.html$/);
  const bar = await saveBar(page);
  await expect(bar.locator("h1")).toHaveText("Save login for 127.0.0.1?");
  await expect(bar.locator(".head p")).toHaveText("dana@example.com");
  await stillClick(bar.getByRole("button", { name: "Save", exact: true }));
  await expect(bar.locator("h1")).toHaveText("Saved");
  expect(requests().filter((r) => r.type === "save").at(-1)).toEqual(expect.objectContaining({ origin: base, username: "dana@example.com", password: generated }));
  await page.close();
});

test("signing in to a saved login with a new password offers Update", async () => {
  const page = await context.newPage();
  await signIn(page, "dana@example.com", "dana changed it");
  const bar = await saveBar(page);
  await expect(bar.locator("h1")).toHaveText("Update password for dana@example.com?");
  await stillClick(bar.getByRole("button", { name: "Update", exact: true }));
  await expect(bar.locator("h1")).toHaveText("Password updated");
  const saved = requests().filter((r) => r.type === "save").at(-1);
  expect(requests().filter((r) => r.type === "update")).toEqual([expect.objectContaining({ itemID: expect.any(String), origin: base, password: "dana changed it" })]);
  expect(saved?.password).not.toBe("dana changed it");
  await page.close();
});

test("signing in with the saved password shows no bar", async () => {
  const page = await context.newPage();
  const before = requests().length;
  await signIn(page, "dana@example.com", "dana changed it");
  await expectNoBar(page, before);
  await page.close();
});

test("a script that submits for the page captures nothing", async () => {
  const page = await context.newPage();
  await page.goto(`${base}/login.html`);
  const before = requests().length;
  await page.evaluate(() => {
    (document.getElementById("username") as HTMLInputElement).value = "eve@example.com";
    (document.getElementById("password") as HTMLInputElement).value = "chosen by the page";
    document.querySelector("form")?.requestSubmit();
  });
  await page.waitForURL(/done\.html/);
  await page.waitForTimeout(3_000);
  expect(page.frames().some(isBar)).toBe(false);
  expect(requests().slice(before).some((r) => r.type === "saveCheck")).toBe(false);
  await page.close();
});

test("a failed sign-in that shows the form again offers nothing until the next attempt", async () => {
  const page = await context.newPage();
  await page.goto(`${base}/login.html`);
  const before = requests().length;
  await page.locator("form").evaluate((form: HTMLFormElement) => (form.action = "login.html"));
  await page.locator("#username").fill("ivan@example.com");
  await page.locator("#password").fill("mistyped");
  await page.getByRole("button", { name: "Sign in" }).click();
  await page.waitForURL(/login\.html\?/);
  await page.waitForTimeout(3_000);
  expect(page.frames().some(isBar)).toBe(false);
  expect(requests().slice(before).some((r) => r.type === "saveCheck")).toBe(false);
  await page.locator("#username").fill("ivan@example.com");
  await page.locator("#password").fill("ivan's real password");
  await page.getByRole("button", { name: "Sign in" }).click();
  const bar = await saveBar(page);
  await expect(bar.locator("h1")).toHaveText("Save login for 127.0.0.1?");
  expect(new Set(requests().slice(before).filter((r) => r.type === "saveCheck").map((r) => r.password))).toEqual(new Set(["ivan's real password"]));
  await page.close();
});

test("the save bar takes Return only after an arrow key", async () => {
  const page = await context.newPage();
  await signIn(page, "judy@example.com", "judy's password");
  const bar = await saveBar(page);
  await bar.getByRole("button", { name: "Not now" }).focus();
  await page.waitForTimeout(600);
  await page.keyboard.press("Enter");
  await expect(bar.locator(".head p")).toHaveText("Press ← or → to choose, then Return");
  await page.keyboard.press("ArrowRight");
  await expect(bar.getByRole("button", { name: "Save", exact: true })).toBeFocused();
  await page.keyboard.press("Enter");
  await expect(bar.locator("h1")).toHaveText("Saved");
  expect(requests().filter((r) => r.type === "save").at(-1)).toEqual(expect.objectContaining({ username: "judy@example.com", password: "judy's password" }));
  await page.close();
});

test("an SPA sign-in that never navigates shows the bar when the form goes away", async () => {
  const page = await context.newPage();
  await page.goto(`${base}/spa.html`);
  await page.locator("#username").fill("frank@example.com");
  await page.locator("#password").fill("frank's password");
  await page.locator("#password").press("Enter");
  const bar = await saveBar(page);
  await expect(bar.locator("h1")).toHaveText("Save login for 127.0.0.1?");
  await expect(bar.locator(".head p")).toHaveText("frank@example.com");
  expect(page.url()).toBe(`${base}/spa.html`);
  await page.close();
});

test("Never for this site stops the bar on the next sign-in", async () => {
  const page = await context.newPage();
  await signIn(page, "grace@example.com", "grace's password");
  const bar = await saveBar(page);
  await stillClick(bar.getByRole("button", { name: "Never for this site" }));
  await expect.poll(() => requests().filter((r) => r.type === "neverSave")).toEqual([expect.objectContaining({ origin: base })]);
  await expect.poll(() => page.frames().some(isBar)).toBe(false);
  const before = requests().length;
  await signIn(page, "heidi@example.com", "heidi's password");
  await expectNoBar(page, before);
  expect(requests().some((r) => r.type === "save" && (r.username === "grace@example.com" || r.username === "heidi@example.com"))).toBe(false);
  await page.close();
});
