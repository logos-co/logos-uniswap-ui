// What this app asks other apps for goes from its backend, uniswap_ui_backend, through
// intents_module. The fixture app uniswap_intents_provider (tests/fixtures/intents-provider)
// provides the four intents and answers as each test tells it; `nix run .#ui-tests` opens it
// beside this app with --intents-attention immediate, so a request opens without a click. The
// chooser offers the provider, it is picked, and the answer reaches this app's view. Asking a
// signer to approve a swap needs a swap waiting on one, which a test profile with no account
// can't make: doctests/test_intents.cpp and probe_intents.qml cover it. Run with
// `nix run .#ui-tests`.
import { readdirSync, readFileSync } from "node:fs";
import { join, resolve } from "node:path";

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

// The view asks (`expression`, in its own context); the chooser offers the provider, which is
// picked; then the state the backend published under `prop`, once it is no longer under way.
async function ask(app, intent, expression, prop) {
  const before = await provider(app, "backend.delivered");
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

run();
