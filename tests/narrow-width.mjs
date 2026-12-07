// At a phone's width the app is one column and nothing on it reaches past the view's right
// edge or the edge of the box it sits in, on Swap, Activity and Settings; its dialogs are
// sheets across the bottom. Widened again, the header is one line and no dialog is a sheet.
// A test profile holds no account, so the account picker is hidden; every screen with
// accounts and data, and the picker, is measured in doctests/probe_narrow_width.qml. Every
// test file shares one window size, so this narrows the view itself. Run with
// `nix run .#ui-tests`.
import { resolve } from "node:path";

if (process.env.UNISWAP_UI_STANDIN) {
  console.log("narrow width: skipped against the stand-in backend (nix run .#ui-tests runs it)");
  process.exit(0);
}

const root = process.env.LOGOS_QT_MCP || new URL("../result-mcp", import.meta.url).pathname;
const { test, run } = await import(resolve(root, "test-framework/framework.mjs"));

// What the app gets in a 390 px window beside Basecamp's sidebar.
const PHONE = 290;

// Evaluated in the context of the object, so the view's ids resolve.
async function evalOn(app, objectName, expression) {
  const match = ((await app.findByProperty("objectName", objectName)).matches ?? [])[0];
  if (!match) throw new Error(`no ${objectName}`);
  const res = await app.inspector.send("evaluate", { objectId: match.id, expression });
  if (res.error) throw new Error(res.error);
  return res.result;
}
const view = (app, expression) => evalOn(app, "uniswapRoot", expression);

async function until(app, expression, description, timeout = 15000) {
  let last;
  await app.waitFor(async () => {
    last = await view(app, expression);
    if (last !== true) throw new Error(`${expression}: ${last}`);
  }, { timeout, interval: 250, description });
}

// The outermost visible items whose right edge passes `top`'s, or the right edge of the
// bordered box they sit in: a frame, a field. A sideways scroller's content is its own, and a
// list view's highlight with no highlight component draws nothing.
const pastTheEdge = (top) => `(function () {
  var out = [], top = ${top}, empty = [];
  function name(it) {
    return (it.objectName ? it.objectName + " " : "")
         + String(it).replace(/\\(0x.*$/, "").replace(/_QMLTYPE_\\d+/, "");
  }
  function bordered(it) {
    if (it.border !== undefined && it.border !== null && it.border.width > 0) return true;
    var bg = it.backgroundItem;
    return bg !== undefined && bg !== null && bg.border !== undefined && bg.border.width > 0;
  }
  function walk(it, limit, box) {
    if (!it || !it.visible || it.width <= 0 || empty.indexOf(it) >= 0) return;
    if (it.highlightItem !== undefined && it.highlightItem !== null && it.highlight === null)
      empty.push(it.highlightItem);
    var right = it.mapToItem(null, 0, 0).x + it.width;
    if (right > limit + 1) {
      out.push(name(it) + " to " + Math.round(right) + " past " + box + " at " + Math.round(limit));
      return;
    }
    if (it.contentWidth !== undefined && it.flickableDirection !== undefined && it.contentWidth > it.width + 1)
      return;
    var b = bordered(it);
    for (var i = 0; i < it.children.length; i++)
      walk(it.children[i], b ? right : limit, b ? name(it) : box);
  }
  walk(top, top.mapToItem(null, 0, 0).x + top.width, "the edge");
  return JSON.stringify(out);
})()`;

// Laid out again after a change, then nothing past the edge.
async function nothingPastTheEdge(app, top, what) {
  let past = [];
  await app.waitFor(async () => {
    past = JSON.parse(await view(app, pastTheEdge(top)));
    if (past.length) throw new Error(past.join(", "));
  }, { timeout: 5000, interval: 250, description: `${what} inside the view` });
}

async function narrow(app) {
  await view(app, `root.anchors.fill = undefined; root.width = ${PHONE}`);
  await until(app, `root.width === ${PHONE}`, "the view narrowed");
}
async function widen(app) {
  await view(app, "root.anchors.fill = root.parent");
  await until(app, "root.width > 800", "the view as wide as its window");
}

// The dialogs a test profile can open. The review, the waiting and the outcome dialogs follow a
// quote or a swap, and are measured by doctests/probe_narrow_width.qml.
const DIALOGS = ["networkSheet", "feeSheet", "slippageSheet", "tokenPicker"];
const TABS = [["Swap", 0], ["Activity", 1], ["Settings", 2]];

async function openDialog(app, dialog) {
  await view(app, `${dialog}.open()`);
  await until(app, `${dialog}.opened`, `${dialog} open`, 5000);
}
async function closeDialog(app, dialog) {
  await view(app, `${dialog}.close()`);
  await until(app, `!${dialog}.visible`, `${dialog} closed`, 5000);
}

test("narrow width: the app is up, with its networks", async (app) => {
  await until(app, "root.ready && root.networks.length > 0", "the app, with the networks it runs on", 60000);
});

test("narrow width: every tab fits a phone, the header wrapped under its title", async (app) => {
  await narrow(app);
  for (const [tab, index] of TABS) {
    await view(app, `root.selectTab(${index})`);
    await nothingPastTheEdge(app, "root", tab);
  }
  await view(app, "root.selectTab(0)");
  if (await evalOn(app, "uniswapHeader", "wrapped") !== true)
    throw new Error("the header's chips are still beside the title");
});

// A dialog measures the page it sits in: a sheet across the bottom of a phone-wide one.
test("narrow width: the dialogs are sheets that fit a phone", async (app) => {
  for (const dialog of DIALOGS) {
    await openDialog(app, dialog);
    if (await view(app, `${dialog}.sheet`) !== true) throw new Error(`${dialog} is not a sheet`);
    await nothingPastTheEdge(app, `${dialog}.contentItem.parent`, dialog);
    await closeDialog(app, dialog);
  }
});

test("narrow width: widened again, the header is one line and no dialog is a sheet", async (app) => {
  await widen(app);
  await app.waitFor(async () => {
    if (await evalOn(app, "uniswapHeader", "wrapped") !== false) throw new Error("wrapped");
  }, { timeout: 5000, interval: 250, description: "the header on one line" });
  await nothingPastTheEdge(app, "root", "the wide app");
  for (const dialog of DIALOGS) {
    await openDialog(app, dialog);
    const sheet = await view(app, `${dialog}.sheet`);
    await closeDialog(app, dialog);
    if (sheet !== false) throw new Error(`${dialog} is a sheet on a wide page`);
  }
});

run();
