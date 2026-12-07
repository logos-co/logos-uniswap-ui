// A swap waiting on a signer, end to end through this app's backend: the approval it asks for,
// what each answer does to the swap, and what the person is told. Against a stand-in
// uniswap_backend (tests/fixtures/standin-backend: one network, one account, and swaps that end
// as the request's `fake` says), so it runs only under `nix run .#ui-tests-swaps`, which
// installs the stand-in in uniswap_backend's place and the provider app beside this one, with
// --intents-attention interactive: a request opens only soon after a click in this app.
import { readdirSync, readFileSync } from "node:fs";
import { join, resolve } from "node:path";

if (!process.env.UNISWAP_UI_STANDIN) {
  console.log("swaps: needs the stand-in backend; run `nix run .#ui-tests-swaps`");
  process.exit(0);
}

const root = process.env.LOGOS_QT_MCP || new URL("../result-mcp", import.meta.url).pathname;
const { test, run } = await import(resolve(root, "test-framework/framework.mjs"));

const APP = "uniswap_ui";
const PROVIDER = "uniswap_intents_provider";
const APPROVE = "evm.signing.approve";
const IN_SIGNER = "Approve this swap in the Signer app to send it.";
const WAITING = "Waiting for you to approve this swap in the Signer app.";

function sessionLog() {
  const logs = join(process.env.BASECAMP_TEST_USER_DIR, "logs");
  const file = readdirSync(logs).filter((f) => /^basecamp_.*\.log$/.test(f)).sort().pop();
  if (!file) throw new Error(`no session log in ${logs}`);
  return readFileSync(join(logs, file), "utf8");
}
const logLine = (needle) => sessionLog().split("\n").find((l) => l.includes(needle));

async function evalOn(app, objectName, expression) {
  const match = ((await app.findByProperty("objectName", objectName)).matches ?? [])[0];
  if (!match) throw new Error(`no ${objectName}`);
  const res = await app.inspector.send("evaluate", { objectId: match.id, expression });
  if (res.error) throw new Error(res.error);
  return res.result;
}
const view = (app, expression) => evalOn(app, "uniswapRoot", expression);
const provider = (app, expression) => evalOn(app, "provider.root", expression);
const visibleApp = (app) => evalOn(app, `sidebar.app.${APP}`, "backend.currentVisibleApp");
const approval = async (app) => JSON.parse(await view(app, "root.backend.approvalAskJson"));
const pause = (ms) => new Promise((r) => setTimeout(r, ms));

async function click(app, target) {
  const [prop, value] = typeof target === "string" ? ["objectName", target] : ["text", target.text];
  const match = ((await app.findByProperty(prop, value)).matches ?? [])[0];
  if (!match) throw new Error(`no ${JSON.stringify(target)}`);
  await app.inspector.send("click", { objectId: match.id });
}

// The app in front with nothing pending, and a click in it, as a person's before Confirm. One
// swap an earlier test left waiting is cancelled first.
async function front(app) {
  if (await view(app, "root.backend.pendingRequestId")) {
    await view(app, "root.backend.cancelSwap()");
    await app.waitFor(async () => {
      if (await view(app, "root.backend.pendingRequestId")) throw new Error("an earlier swap still waits");
    }, { timeout: 20000, interval: 250, description: "an earlier swap to end" });
  }
  if (await visibleApp(app) !== APP) {
    await click(app, `sidebar.app.${APP}`);
    await app.waitFor(async () => {
      if (await visibleApp(app) !== APP) throw new Error(await visibleApp(app));
    }, { timeout: 10000, interval: 250, description: "the app in front" });
  }
  await click(app, { text: "Swap tokens from your Ethereum accounts." });
}

// submitSwap's argument for a swap the stand-in makes as `fake` says.
const swapRequest = (fake) => JSON.stringify(JSON.stringify({
  chainId: 11155111, tokenIn: "ETH", tokenOut: "0x1c7D4B196Cb0C7B01d743Fbc6116a902379C7238", amountIn: "0.01", fake }));
// How many swaps the stand-in has made so far.
const made = () => (sessionLog().match(/uniswap_backend \(stand-in\): swap standin_swap_\d+ awaits/g) ?? []).length;

// A swap submitted the moment after a click in the app, as Confirm would; its request id.
async function swap(app, fake) {
  await front(app);
  await view(app, `root.backend.submitSwap(${swapRequest(fake)})`);
  let id = "";
  await app.waitFor(async () => {
    id = await view(app, "root.backend.pendingRequestId");
    if (!id) throw new Error(`no swap pending; ${await view(app, "root.backend.swapError")}`);
  }, { timeout: 20000, interval: 250, description: "the swap to wait on a signer" });
  return id;
}

// The chooser for the approval, offering the provider, which is picked.
async function pickProvider(app) {
  await app.waitFor(async () => {
    const shown = await evalOn(app, "intentChooserConfirm",
      `JSON.stringify({ visible: root.visible, intent: d.intentName, offered: d.providers.map(function (p) { return p.moduleName }) })`);
    const s = JSON.parse(shown);
    if (!s.visible || s.intent !== APPROVE || !s.offered.includes(PROVIDER)) throw new Error(shown);
  }, { timeout: 20000, interval: 250, description: "the chooser for the approval" });
  await evalOn(app, "intentChooserConfirm", `d.answer("${PROVIDER}")`);
}

async function settled(app, id, timeout = 30000) {
  await app.waitFor(async () => {
    if (await view(app, "root.backend.pendingRequestId") === id) throw new Error("still pending");
  }, { timeout, interval: 250, description: `${id} to settle` });
  return JSON.parse(await view(app, "root.backend.lastSwapOutcomeJson") || "{}");
}

async function approvalEnds(app, handle) {
  let a = {};
  await app.waitFor(async () => {
    a = await approval(app);
    if (a.handle !== handle || a.state === "asking" || a.state === "waiting") throw new Error(JSON.stringify(a));
  }, { timeout: 20000, interval: 250, description: "the approval's answer" });
  return a;
}

const waitingWords = (app) => evalOn(app, "pendingLabel", "text");

test("swaps: the app is up on the stand-in, beside the provider", async (app) => {
  await app.waitFor(async () => {
    if (await view(app, "root.ready") !== true) throw new Error("the app");
    if (await provider(app, "ready") !== true) throw new Error("the provider");
    if (!(await view(app, "root.backend.networksJson")).includes("11155111")) throw new Error("the stand-in's network");
  }, { timeout: 60000, interval: 500, description: "the app, the provider and the stand-in" });
});

test("swaps: a signer's bad_request withdraws the swap", async (app) => {
  await provider(app, `backend.setAnswer("${APPROVE}", false, "bad_request")`);
  const id = await swap(app, {});
  await pickProvider(app);
  const outcome = await settled(app, id);
  if (outcome.status !== "cancelled") throw new Error(`outcome ${JSON.stringify(outcome)}`);
  const said = logLine(`cancel_swap ${id}:`);
  if (!said || !said.includes('"ok":true')) throw new Error(`the stand-in said ${said}`);
});

test("swaps: a cancel the backend refuses leaves the swap to the poll, which settles it", async (app) => {
  await provider(app, `backend.setAnswer("${APPROVE}", false, "bad_request")`);
  const id = await swap(app, { cancel: "refuse", settleAfterPolls: 10 });
  const handle = await view(app, "root.backend.pendingApprovalHandle");
  await pickProvider(app);
  const a = await approvalEnds(app, handle);
  if (a.error !== "bad_request") throw new Error(JSON.stringify(a));
  await app.waitFor(async () => {
    if (!logLine(`cancel_swap ${id}:`)) throw new Error("not asked to cancel");
  }, { timeout: 10000, interval: 250, description: "the cancel" });
  if (!logLine(`cancel_swap ${id}:`).includes("already claimed")) throw new Error(logLine(`cancel_swap ${id}:`));
  if (await view(app, "root.backend.pendingRequestId") !== id) throw new Error("the refused cancel ended the swap");
  if (await view(app, "root.showOutcome") === true) throw new Error("an outcome is shown for a swap still going");
  const outcome = await settled(app, id);
  if (outcome.status !== "broadcast") throw new Error(`outcome ${JSON.stringify(outcome)}`);
});

test("swaps: after timeout the swap stays, approvable in the Signer", async (app) => {
  await provider(app, `backend.setAnswer("${APPROVE}", false, "timeout")`);
  const id = await swap(app, {});
  const handle = await view(app, "root.backend.pendingApprovalHandle");
  await pickProvider(app);
  const a = await approvalEnds(app, handle);
  if (a.error !== "timeout") throw new Error(JSON.stringify(a));
  await pause(3000);
  if (await view(app, "root.backend.pendingRequestId") !== id) throw new Error("the swap ended on timeout");
  if (logLine(`cancel_swap ${id}:`)) throw new Error("cancelled on timeout");
  const words = await waitingWords(app);
  if (words !== IN_SIGNER) throw new Error(`the dialog says ${words}`);
  await view(app, "root.backend.cancelSwap()");
  if ((await settled(app, id)).status !== "cancelled") throw new Error("not cancelled by hand");
});

test("swaps: a slow build asks outside the click's window; the dialog still says where to approve", async (app) => {
  await provider(app, `backend.setAnswer("${APPROVE}", false, "hold")`);
  const before = await provider(app, "backend.delivered");
  const id = await swap(app, { buildMs: 3500 });
  const handle = await view(app, "root.backend.pendingApprovalHandle");
  await app.waitFor(async () => {
    const a = await approval(app);
    if (a.handle !== handle || a.state !== "waiting") throw new Error(JSON.stringify(a));
  }, { timeout: 15000, interval: 250, description: "the approval asked" });
  for (let i = 0; i < 8; ++i) {
    await pause(500);
    const chooser = ((await app.findByProperty("objectName", "intentChooserConfirm")).matches ?? [])[0];
    if (chooser && await evalOn(app, "intentChooserConfirm", "root.visible") === true)
      throw new Error("opened outside the click's window");
  }
  if (await provider(app, "backend.delivered") !== before) throw new Error("delivered without being opened");
  const words = await waitingWords(app);
  if (words !== WAITING) throw new Error(`the dialog says ${words}`);
  await view(app, "root.backend.cancelSwap()");
  if ((await settled(app, id)).status !== "cancelled") throw new Error("not cancelled by hand");
});

test("swaps: a swap that settles withdraws its approval, so the Signer's late answer is refused", async (app) => {
  await provider(app, `backend.setAnswer("${APPROVE}", false, "hold")`);
  const id = await swap(app, { settleAfterPolls: 8 });
  await pickProvider(app);
  await app.waitFor(async () => {
    if (await provider(app, "backend.held") !== 1) throw new Error("not held");
  }, { timeout: 15000, interval: 250, description: "the provider holding the approval" });
  const outcome = await settled(app, id);
  if (outcome.status !== "broadcast") throw new Error(`outcome ${JSON.stringify(outcome)}`);
  await pause(1000);
  await provider(app, "backend.answerHeld(true, \"\")");
  let said = "";
  await app.waitFor(async () => {
    said = await provider(app, "backend.lastRespond");
    if (!said) throw new Error("no reply yet");
  }, { timeout: 15000, interval: 250, description: "intents_module's reply to the late answer" });
  if (said !== "refused") throw new Error(`intents_module ${said} an answer about a withdrawn request`);
});

// The view's copy of what is pending lags, so submitSwap guards itself: a second call, before
// the first's answer or after it, starts no second swap and leaves the first as it was.
test("swaps: submitSwap again while a swap is handed over, or waits on a signer, starts nothing", async (app) => {
  await provider(app, `backend.setAnswer("${APPROVE}", false, "hold")`);
  await front(app);
  const before = made();
  await view(app, `root.backend.submitSwap(${swapRequest({ buildMs: 3000 })})`);
  await view(app, `root.backend.submitSwap(${swapRequest({})})`);
  let id = "";
  await app.waitFor(async () => {
    id = await view(app, "root.backend.pendingRequestId");
    if (!id) throw new Error("no swap pending");
  }, { timeout: 20000, interval: 250, description: "the first swap to wait on a signer" });
  await view(app, `root.backend.submitSwap(${swapRequest({})})`);
  await pause(3000);
  if (await view(app, "root.backend.pendingRequestId") !== id) throw new Error("a second submit displaced the first swap");
  if (made() !== before + 1) throw new Error(`the stand-in made ${made() - before} swaps`);
  if (await view(app, "root.backend.swapSubmitting") !== false) throw new Error("still submitting");
  const refused = sessionLog().split("\n").filter((l) => l.includes(`${APP}: a submit while another swap is`));
  if (refused.length < 2) throw new Error(`refusals logged: ${refused.length}`);
  await view(app, "root.backend.cancelSwap()");
  if ((await settled(app, id)).status !== "cancelled") throw new Error("not cancelled by hand");
});

// A submit whose answer never comes may still have made the swap: it is said to be unknown,
// with where to look, and the next submit works. The review can't be put away meanwhile.
test("swaps: a submit with no answer is not known, never 'nothing was sent'; the next one works", async (app) => {
  await provider(app, `backend.setAnswer("${APPROVE}", false, "hold")`);
  await front(app);
  // As Confirm does, with the review up; the stand-in outlasts the call's 82 s.
  await view(app, `reviewDialog.open(); reviewDialog.shownError = ""; root.swapSubmitting = true; root.backend.submitSwap(${swapRequest({ buildMs: 90000 })})`);
  await app.waitFor(async () => {
    if (await view(app, "root.backend.swapSubmitting") !== true) throw new Error("not submitting");
  }, { timeout: 10000, interval: 250, description: "the backend submitting" });
  if (await evalOn(app, "reviewCancel", "enabled") !== false) throw new Error("Back is on while the swap is handed over");
  await view(app, "reviewDialog.cancelled()");
  await pause(500);
  if (await view(app, "reviewDialog.visible") !== true) throw new Error("Back closed the review while the swap was handed over");
  if (await view(app, "reviewDialog.closePolicy") !== 0) throw new Error("Escape or a press outside would close it");
  await app.waitFor(async () => {
    if (await view(app, "root.backend.swapSubmitUnknown") !== true) throw new Error("not given up on yet");
  }, { timeout: 100000, interval: 1000, description: "the submit given up on" });
  if (await view(app, "root.backend.swapSubmitting") !== false) throw new Error("still submitting");
  if (await view(app, "root.backend.pendingRequestId")) throw new Error("a swap pending");
  const words = await evalOn(app, "reviewError", "text");
  if (!/may have been made/.test(words) || /Nothing was sent|did not answer/.test(words)) throw new Error(`the review says ${words}`);
  if (!logLine(`${APP}: a submit's call failed; whether the swap was made is not known`)
      && !logLine(`${APP}: a submit got no answer`)) throw new Error("not logged");
  await view(app, "reviewDialog.close()");
  await pause(500);
  if (await view(app, "root.swapPageError") !== words) throw new Error(`the page says ${await view(app, "root.swapPageError")}`);
  const id = await swap(app, {});
  if (await view(app, "root.backend.swapSubmitUnknown") !== false) throw new Error("still unknown after the next swap");
  await view(app, "root.backend.cancelSwap()");
  if ((await settled(app, id)).status !== "cancelled") throw new Error("not cancelled by hand");
});

// Last: Basecamp loads intents_module again, and the approval it held is gone with it.
// A wallets.unlock that ends `failed` or `timeout` may have unlocked the wallets all the same, so
// the accounts are read again. The answer comes once the provider settles it, through the backend's
// settled handler: that one read again only on `ok`.
const accountReads = () => (sessionLog().match(/uniswap_backend \(stand-in\): accounts read/g) ?? []).length;
for (const code of ["failed", "timeout"]) {
  test(`swaps: a wallets.unlock that ends ${code} reads the accounts again`, async (app) => {
    await provider(app, `backend.setAnswer("wallets.unlock", false, "${code}")`);
    await front(app);
    await view(app, `root.unlockWallets(["seed_1"])`);
    await app.waitFor(async () => {
      const shown = await evalOn(app, "intentChooserConfirm",
        `JSON.stringify({ visible: root.visible, intent: d.intentName, offered: d.providers.map(function (p) { return p.moduleName }) })`);
      const c = JSON.parse(shown);
      if (!c.visible || c.intent !== "wallets.unlock" || !c.offered.includes(PROVIDER)) throw new Error(shown);
    }, { timeout: 20000, interval: 250, description: "the chooser for wallets.unlock" });
    const before = accountReads();
    await evalOn(app, "intentChooserConfirm", `d.answer("${PROVIDER}")`);
    await app.waitFor(async () => {
      const u = JSON.parse(await view(app, "root.backend.unlockJson"));
      if (u.state !== "error" || u.error !== code) throw new Error(JSON.stringify(u));
    }, { timeout: 20000, interval: 250, description: `the unlock to end ${code}` });
    await app.waitFor(async () => {
      if (accountReads() <= before) throw new Error("no read of the accounts yet");
    }, { timeout: 10000, interval: 250, description: "the accounts read again" });
  });
}

test("swaps: when intents_module starts over, the approval ends as failed and the swap stays", async (app) => {
  await provider(app, `backend.setAnswer("${APPROVE}", false, "hold")`);
  const id = await swap(app, {});
  const handle = await view(app, "root.backend.pendingApprovalHandle");
  await pickProvider(app);
  await app.waitFor(async () => {
    if (await provider(app, "backend.held") !== 1) throw new Error("not held");
  }, { timeout: 15000, interval: 250, description: "the provider holding the approval" });
  let pid = null;
  for (const entry of readdirSync("/proc")) {
    if (!/^\d+$/.test(entry)) continue;
    try { if (readFileSync(`/proc/${entry}/maps`, "utf8").includes("intents_module_plugin")) pid = Number(entry); } catch {}
  }
  if (!pid) throw new Error("no intents_module process");
  process.kill(pid, "SIGKILL");
  const a = await approvalEnds(app, handle);
  if (a.error !== "failed") throw new Error(JSON.stringify(a));
  if (!logLine(`${APP}: intents_module started over`)) throw new Error("the backend did not say intents_module started over");
  if (await view(app, "root.backend.pendingRequestId") !== id) throw new Error("the swap ended with intents_module");
  const words = await waitingWords(app);
  if (words !== IN_SIGNER) throw new Error(`the dialog says ${words}`);
  await view(app, "root.backend.cancelSwap()");
  if ((await settled(app, id)).status !== "cancelled") throw new Error("not cancelled by hand");
});

run();
