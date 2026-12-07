// What this app asks other apps for goes from its backend, uniswap_ui_backend, through
// intents_module. The fixture app uniswap_intents_provider (tests/fixtures/intents-provider)
// provides the four intents and answers as each test tells it; `nix run .#ui-tests` opens it
// beside this app with --intents-attention interactive: Basecamp opens a request only soon
// after a click in the asking app's screen, so each ask follows one, as a person's would. The
// chooser offers the provider, it is picked, and the answer reaches this app's view. Asking a
// signer to approve a swap needs a swap waiting on one: tests/swaps.mjs makes them against a
// stand-in backend. Run with `nix run .#ui-tests`.
import { readdirSync, readFileSync } from "node:fs";
import { join, resolve } from "node:path";

if (process.env.UNISWAP_UI_STANDIN) {
  console.log("intents: skipped against the stand-in backend (nix run .#ui-tests runs it)");
  process.exit(0);
}

const root = process.env.LOGOS_QT_MCP || new URL("../result-mcp", import.meta.url).pathname;
const { test, run } = await import(resolve(root, "test-framework/framework.mjs"));

const APP = "uniswap_ui";
const PROVIDER = "uniswap_intents_provider";

function sessionLog() {
  const logs = join(process.env.BASECAMP_TEST_USER_DIR, "logs");
  const file = readdirSync(logs).filter((f) => /^basecamp_.*\.log$/.test(f)).sort().pop();
  if (!file) throw new Error(`no session log in ${logs}`);
  return readFileSync(join(logs, file), "utf8");
}

// Evaluated in the context of the object, so the ids of its file resolve.
async function evalOn(app, objectName, expression) {
  const match = ((await app.findByProperty("objectName", objectName)).matches ?? [])[0];
  if (!match) throw new Error(`no ${objectName}`);
  const res = await app.inspector.send("evaluate", { objectId: match.id, expression });
  if (res.error) throw new Error(res.error);
  return res.result;
}
const view = (app, expression) => evalOn(app, "uniswapRoot", expression);
const provider = (app, expression) => evalOn(app, "provider.root", expression);

// Basecamp's sidebar anchors live in its own engine, where `backend` is.
const visibleApp = (app) => evalOn(app, `sidebar.app.${APP}`, "backend.currentVisibleApp");

// `target`: an objectName, or { text } for an item showing that text.
async function click(app, target) {
  const [prop, value] = typeof target === "string" ? ["objectName", target] : ["text", target.text];
  const match = ((await app.findByProperty(prop, value)).matches ?? [])[0];
  if (!match) throw new Error(`no ${JSON.stringify(target)}`);
  await app.inspector.send("click", { objectId: match.id });
}

// The app in front, then a click on its subtitle, which does nothing: the next request its
// backend makes opens.
async function clickInApp(app) {
  if (await visibleApp(app) !== APP) {
    await click(app, `sidebar.app.${APP}`);
    await app.waitFor(async () => {
      if (await visibleApp(app) !== APP) throw new Error(await visibleApp(app));
    }, { timeout: 10000, interval: 250, description: "the app in front" });
  }
  await click(app, { text: "Swap tokens from your Ethereum accounts." });
}

// The view asks (`expression`, in its own context); the chooser offers the provider, which is
// picked; then the state the backend published under `prop`, once it is no longer under way.
async function ask(app, intent, expression, prop) {
  const before = await provider(app, "backend.delivered");
  await clickInApp(app);
  await view(app, expression);
  await app.waitFor(async () => {
    const shown = await evalOn(app, "intentChooserConfirm",
      `JSON.stringify({ visible: root.visible, intent: d.intentName, offered: d.providers.map(function (p) { return p.moduleName }) })`);
    const s = JSON.parse(shown);
    if (!s.visible || s.intent !== intent || !s.offered.includes(PROVIDER))
      throw new Error(`${shown}; the app: ${await view(app, `root.backend.${prop}`)}`);
  }, { timeout: 20000, interval: 250, description: `the chooser for ${intent} offering the provider` });
  await evalOn(app, "intentChooserConfirm", `d.answer("${PROVIDER}")`);
  let state = {};
  await app.waitFor(async () => {
    state = JSON.parse(await view(app, `root.backend.${prop}`));
    if (state.state === "asking" || state.state === "waiting") throw new Error(JSON.stringify(state));
  }, { timeout: 20000, interval: 250, description: `the answer to ${intent}` });
  if (await provider(app, "backend.delivered") !== before + 1) throw new Error("the provider was not asked once");
  return { state, delivered: JSON.parse(await provider(app, "backend.lastJson")) };
}

function askedBy(delivered, intent) {
  if (delivered.intent !== intent) throw new Error(`the provider got ${delivered.intent}`);
  if (delivered.requester !== `${APP}_backend`)
    throw new Error(`asked by ${delivered.requester}, not the app's backend`);
}

test("intents: the app and the provider are up", async (app) => {
  await app.waitFor(async () => {
    if (await view(app, "root.ready") !== true) throw new Error("the app");
    if (await provider(app, "ready") !== true) throw new Error("the provider");
  }, { timeout: 60000, interval: 500, description: "both views and their backends" });
});

test("intents: evm.accounts.manage, refused by the provider, is said in words", async (app) => {
  await provider(app, `backend.setAnswer("evm.accounts.manage", false, "failed")`);
  const { state, delivered } = await ask(app, "evm.accounts.manage",
    `root.askFor("evm.accounts.manage", "No app on this device manages accounts.")`, "handoffJson");
  askedBy(delivered, "evm.accounts.manage");
  if (state.state !== "error" || state.error !== "failed") throw new Error(JSON.stringify(state));
  const note = await view(app, "root.intentNote");
  if (note !== "That request did not go through (failed).") throw new Error(`the note: ${note}`);
});

test("intents: evm.token_lists.configure, taken by the provider, leaves no note", async (app) => {
  await provider(app, `backend.setAnswer("evm.token_lists.configure", true, "")`);
  const { state, delivered } = await ask(app, "evm.token_lists.configure",
    `root.askFor("evm.token_lists.configure", "No app on this device manages token lists.")`, "handoffJson");
  askedBy(delivered, "evm.token_lists.configure");
  if (state.state !== "ok") throw new Error(JSON.stringify(state));
  if (await view(app, "root.intentNote") !== "") throw new Error("a note after a hand-off that went through");
});

test("intents: wallets.unlock carries the seeds, and a refusal asks to try again", async (app) => {
  await provider(app, `backend.setAnswer("wallets.unlock", true, "")`);
  let r = await ask(app, "wallets.unlock", `root.unlockWallets(["seed_1"])`, "unlockJson");
  askedBy(r.delivered, "wallets.unlock");
  if (JSON.stringify(r.delivered.params) !== JSON.stringify({ seeds: ["seed_1"] }))
    throw new Error(`the provider got ${JSON.stringify(r.delivered.params)}`);
  if (r.state.state !== "ok" || await view(app, "root.unlockNote") !== "") throw new Error(JSON.stringify(r.state));
  await provider(app, `backend.setAnswer("wallets.unlock", false, "bad_request")`);
  r = await ask(app, "wallets.unlock", `root.unlockWallets(["seed_1"])`, "unlockJson");
  if (r.state.state !== "error" || r.state.error !== "bad_request") throw new Error(JSON.stringify(r.state));
  const note = await view(app, "root.unlockNote");
  if (note !== "The wallet was not unlocked. Try again.") throw new Error(`the note: ${note}`);
  const dropped = sessionLog().split("\n").find((l) => l.includes(`dropped a response from ${PROVIDER}_backend`));
  if (dropped) throw new Error(dropped);
});

test("intents: wallets.unlock that fails says it isn't known whether the wallet was unlocked", async (app) => {
  await provider(app, `backend.setAnswer("wallets.unlock", false, "failed")`);
  const r = await ask(app, "wallets.unlock", `root.unlockWallets(["seed_1"])`, "unlockJson");
  if (r.state.state !== "error" || r.state.error !== "failed") throw new Error(JSON.stringify(r.state));
  const note = await view(app, "root.unlockNote");
  if (note !== "It isn't known whether the wallet was unlocked. Check the Signer app before trying again.")
    throw new Error(`the note: ${note}`);
});

// Closing the app unloads its backend, which withdraws the asks it left open: the provider's late
// answer is refused. It closes and reopens the app.
test("intents: closing the app withdraws its open asks", async (app) => {
  await provider(app, `backend.setAnswer("wallets.unlock", false, "hold")`);
  const held = await provider(app, "backend.held");
  await clickInApp(app);
  await view(app, `root.unlockWallets(["seed_1"])`);
  await app.waitFor(async () => {
    const s = JSON.parse(await evalOn(app, "intentChooserConfirm",
      `JSON.stringify({ visible: root.visible, intent: d.intentName, offered: d.providers.map(function (p) { return p.moduleName }) })`));
    if (!s.visible || s.intent !== "wallets.unlock" || !s.offered.includes(PROVIDER)) throw new Error(JSON.stringify(s));
  }, { timeout: 20000, interval: 250, description: "the chooser for wallets.unlock offering the provider" });
  await evalOn(app, "intentChooserConfirm", `d.answer("${PROVIDER}")`);
  await app.waitFor(async () => {
    if (await provider(app, "backend.held") !== held + 1) throw new Error("not held yet");
    if (JSON.parse(await view(app, "root.backend.unlockJson")).state !== "waiting") throw new Error("not waiting");
  }, { timeout: 20000, interval: 250, description: "the ask delivered, and waiting" });
  try {
    // Basecamp's own backend, in the chooser's context.
    await evalOn(app, "intentChooserConfirm", `(backend.unloadUiModule("${APP}"), true)`);
    await app.waitFor(async () => {
      if (!sessionLog().includes(`Module unloaded: ${APP}_backend`)) throw new Error("not yet");
    }, { timeout: 20000, interval: 250, description: "the app's backend unloaded" });
    const responds = await provider(app, "backend.responds");
    await provider(app, `(backend.answerHeld(true, ""), true)`);
    await app.waitFor(async () => {
      if (await provider(app, "backend.responds") <= responds) throw new Error("not yet");
    }, { timeout: 20000, interval: 250, description: "intents_module's word on the late answer" });
    const r = await provider(app, "backend.lastRespond");
    if (r !== "refused") throw new Error(`the late answer to the closed app's ask was ${r}`);
  } finally {
    await evalOn(app, "intentChooserConfirm", `(backend.loadUiModule("${APP}"), true)`);
    await app.waitFor(async () => {
      if (await view(app, "root.ready") !== true) throw new Error("not yet");
    }, { timeout: 60000, interval: 500, description: "the app to open again" });
  }
});

// intents_module's process, by the plugin it maps (Linux /proc), as Basecamp's own tests find it.
function intentsModulePid() {
  for (const entry of readdirSync("/proc")) {
    if (!/^\d+$/.test(entry)) continue;
    let maps = "";
    try { maps = readFileSync(`/proc/${entry}/maps`, "utf8"); } catch { continue; }
    if (maps.includes("intents_module_plugin")) return Number(entry);
  }
  return null;
}
const pause = (ms) => new Promise((r) => setTimeout(r, ms));

// An ask whose request() call is still on its way when the app closes: the unload waits for the
// reply and withdraws what intents_module took. Before, the reply found no backend, and the request
// stayed with intents_module, to open at the next click in the app. intents_module is stopped
// (SIGSTOP, Linux) so the call is sure to be on its way. Last: it closes and reopens the app.
test("intents: closing the app while an ask is on its way withdraws it once intents_module takes it", async (app) => {
  await provider(app, `backend.setAnswer("wallets.unlock", true, "")`);
  const delivered = await provider(app, "backend.delivered");
  await clickInApp(app);
  const unloaded = () => (sessionLog().match(new RegExp(`Module unloaded: ${APP}_backend`, "g")) ?? []).length;
  const before = unloaded();
  let early = false;
  const pid = intentsModulePid();
  if (!pid) throw new Error("no intents_module process");
  process.kill(pid, "SIGSTOP");
  let stopped = true;
  const resume = () => { if (stopped) { stopped = false; process.kill(pid, "SIGCONT"); } };
  // Let it go on whatever waits for it meanwhile: Basecamp's own calls to it would wait too.
  const timer = setTimeout(resume, 2500);
  try {
    await view(app, `root.unlockWallets(["seed_1"])`);
    await app.waitFor(async () => {
      const u = JSON.parse(await view(app, "root.backend.unlockJson"));
      if (u.state !== "asking") throw new Error(JSON.stringify(u));
    }, { timeout: 2000, interval: 100, description: "the ask on its way" });
    await evalOn(app, "intentChooserConfirm", `(backend.unloadUiModule("${APP}"), true)`);
    // Still loaded while its ask is on its way: the unload waits for the reply.
    await pause(1500);
    early = unloaded() > before;
    await pause(1500);
  } finally {
    clearTimeout(timer);
    resume();
  }
  if (early) throw new Error("the backend unloaded with its ask still on its way, so nothing could withdraw it");
  await app.waitFor(async () => {
    if (unloaded() <= before) throw new Error("not yet");
  }, { timeout: 30000, interval: 250, description: "the app's backend unloaded" });
  await evalOn(app, "intentChooserConfirm", `(backend.loadUiModule("${APP}"), true)`);
  await app.waitFor(async () => {
    if (await view(app, "root.ready") !== true) throw new Error("not yet");
  }, { timeout: 60000, interval: 500, description: "the app to open again" });
  // A click in the app opens what it asked before it closed, if intents_module still holds it.
  await clickInApp(app);
  for (let k = 0; k < 16; ++k) {
    await pause(250);
    const shown = JSON.parse(await evalOn(app, "intentChooserConfirm",
      `JSON.stringify({ visible: root.visible, intent: d.intentName })`));
    if (shown.visible && shown.intent === "wallets.unlock")
      throw new Error("the ask made as the app closed is still open, and opened at the next click");
  }
  if (await provider(app, "backend.delivered") !== delivered) throw new Error("the provider got the closed app's ask");
});

run();
