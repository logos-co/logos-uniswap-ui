#!/usr/bin/env python3
"""Source assertions for uniswap_ui: the claims a file can answer for, with no app.

Everything here is a grep with a reason. The rules a table can RUN live in test_apply.cpp;
the bindings live in the probes. What is left for a grep is what neither can see, asserted
as an ABSENCE where possible: no password anywhere on the contract, no backend-authored
string rendered as markup, no scoped setter outside publishScope.
"""
import re
import sys
import json
from pathlib import Path

HERE = Path(__file__).resolve().parent
SRC = HERE.parent / "src"
REP = (SRC / "uniswap_ui.rep").read_text()
QML = (SRC / "qml" / "UniswapView.qml").read_text()
CPP = (SRC / "uniswap_ui_backend.cpp").read_text()
HDR = (SRC / "uniswap_ui_backend.h").read_text()
META = json.loads((HERE.parent / "metadata.json").read_text())
# A dependency entry is a bare name or `{ name, version }`; compare names, or an
# object entry would never equal the string being looked for.
DEPS = [d if isinstance(d, str) else d["name"] for d in META["dependencies"]]

failures = 0


def check(label, got, want=True):
    global failures
    ok = got == want
    if not ok:
        failures += 1
    print(f"  {'PASS' if ok else 'FAIL'}  {label}   got={got!r}")


print("0. the contract carries no secret, and never may")
REP_CODE = "\n".join(l.split("//")[0] for l in REP.splitlines())
check("no password parameter on the .rep", re.search(r"password", REP_CODE, re.I) is None)
check("...though the comment forbidding one is there", "NO password" in REP)
check("...nor on the backend", re.search(r"password|privateKey|mnemonic|seed", CPP + HDR, re.I) is None)
check("the view never calls a module itself", "logos.module(" in QML and ".call(" not in QML)
# Every ask goes from the backend through intents_module; the view only hands the backend
# what to ask. Basecamp's QML intent path is gone from every view file, the kits included.
VIEW_FILES = sorted(p for p in (SRC / "qml").rglob("*") if p.suffix in (".qml", ".js"))
QML_PATH = [f"{p.relative_to(SRC)}: {needle}" for p in VIEW_FILES for needle in
            ("logos.request(", "logos.respond(", "onIntentRequested") if needle in p.read_text()]
check("no view file asks or answers on Basecamp's QML intent path", QML_PATH, [])
check("...read over the view's files, which are there",
      any(p.name == "UniswapView.qml" for p in VIEW_FILES) and len(VIEW_FILES) >= 2, True)
check("the only intents are the four declared, asked by the backend",
      sorted(set(re.findall(r'QStringLiteral\("((?:evm|wallets)\.[a-z_.]+)"\)', CPP))),
      ["evm.accounts.manage", "evm.signing.approve", "evm.token_lists.configure", "wallets.unlock"])
check("...each one the backend's metadata declares in `uses`",
      sorted(u["intent"] for u in META["uses"]),
      ["evm.accounts.manage", "evm.signing.approve", "evm.token_lists.configure", "wallets.unlock"])

print("0a. backend-authored strings are rendered as plain text")
# Every LogosText whose text reads a backend property or a module reply carries PlainText.
# Judged on the `text:` expression alone: a `visible:` that reads a reply renders nothing.
# The vendored kit renders the sender's figures too, so its files are read with the view.
KIT = "".join(f.read_text() for f in sorted((SRC / "qml" / "kit").glob("*.qml")))
blocks = re.findall(r"LogosText \{(.*?)\n\s*\}", QML + KIT, re.S)
def text_expr(block):
    m = re.search(r"\n\s*text: (.*?)(?=\n\s*[a-zA-Z.]+: |\n\s*\}|$)", block, re.S)
    return m.group(1) if m else ""
# A component's own property (`row.label`, `card.heading`) is authored here; a reply's is not.
rendered = [b for b in blocks
            if re.search(r"backend\.|modelData\.|root\.swapOutcome|\.error\b|\.reason\b|\.message\b|\.symbol\b|\.name\b", text_expr(b))
            and not re.match(r"\s*(row|card|glyph)\.", text_expr(b))]
lacking = [b.strip().splitlines()[0] for b in rendered if "textFormat: Text.PlainText" not in b]
check("every LogosText whose text is a reply sets PlainText", lacking, [])
check("...and that rule caught a real number of them", len(rendered) >= 12)

print("0b. the scoped state reaches the view through one door")
setters = re.findall(r"\bset(BalancesJson|BalancesRoute|QuoteJson|QuoteRequestJson|QuoteStale|SwapError|SwapsJson|TokensJson|CatalogueJson|FeeTiersJson|VerifiedProxyJson|ScopedDataFresh)\(", CPP)
body = CPP[CPP.index("void UniswapUiBackend::publishScope"):]
body = body[:body.index("\n}\n")]
inside = re.findall(r"\bset(BalancesJson|BalancesRoute|QuoteJson|QuoteRequestJson|QuoteStale|SwapError|SwapsJson|TokensJson|CatalogueJson|FeeTiersJson|VerifiedProxyJson|ScopedDataFresh)\(", body)
check("no scoped setter is called outside publishScope", len(setters), len(inside))
check("...and publishScope writes all twelve", sorted(set(inside)), sorted({
    "BalancesJson", "BalancesRoute", "QuoteJson", "QuoteRequestJson", "QuoteStale", "SwapError",
    "SwapsJson", "TokensJson", "CatalogueJson", "FeeTiersJson", "VerifiedProxyJson", "ScopedDataFresh"}))

print("0c. every module call is bounded")
async_calls = re.findall(r"AsyncResult\(", CPP)
# A call the unload makes is budgeted from the time it has left: timeLeftMs(budget).
timeouts = re.findall(r"Timeout\((?:timeLeftMs\()?k(?:(?:Call|SwapCall)BudgetMs|IntentCallMs)\)?\)", CPP)
check("every AsyncResult call carries a budget", len(async_calls), len(timeouts))
check("...and there are calls to bound", len(async_calls) >= 8)
check("a quote and a swap wait for the backend's whole allowance",
      len(re.findall(r"Timeout\(kSwapCallBudgetMs\)", CPP)), 2)
sync_calls = re.findall(r"modules\(\)\.[a-z_]+\.([a-z_]+)\(", CPP)
check("the synchronous calls are the cheap reads and the cancel alone",
      sorted(set(sync_calls)), sorted({"networks", "tokens", "accounts", "cancel_swap"}))

print("0d. this view has one dependency, its backend")
check("uniswap_backend is the only dependency", DEPS, ["uniswap_backend"])
check("...and the only client the view's C++ calls", sorted(set(re.findall(r"modules\(\)\.([a-z_]+)\.", CPP))),
      ["uniswap_backend"])
check("...so no module the backend composes is reached around it",
      re.search(r"keystore_module|tx_sender_module|uniswap_module|eth_wallet_backend", CPP + HDR) is None)
check("the chain selector is part of the contract and view",
      "selectNetwork(int chainId)" in REP and 'objectName: "chainChip"' in QML
      and 'objectName: "networkSheet"' in QML)
check("the chip opens the Network sheet, whose rows select a chain",
      "TapHandler { onTapped: networkSheet.open() }" in QML
      and "root.backend.selectNetwork(modelData.chainId)" in QML)
check("...and a row is ticked by the published chain, not by an index",
      "checked: modelData.chainId === root.net.chainId" in QML)

print("0e. the swap is offered only when the quote says it can be paid for")
check("the button is enabled on the ready state alone",
      re.search(r'objectName: "swapButton".*?enabled: root\.ready && !root\.submitting\s*&& swapForm\.state === "ready"', QML, re.S) is not None)
check("the review confirm is what submits", "root.backend.submitSwap(swapForm.formRequest)" in QML)
check("...and the swap button only opens the review", re.search(r'objectName: "swapButton".*?onClicked: reviewDialog\.open\(\)', QML, re.S) is not None)

print("0f. an error shows only where its action was taken")
check("the review shows its own refusal, never the live swapError",
      "error: shownError" in QML and "error: root.ready ? root.backend.swapError" not in QML)
check("no line renders swapError or lastError raw",
      re.search(r"text: root\.ready \? root\.backend\.(swapError|lastError)", QML) is None)
check("errors lose their machine code", "Errors.human(" in QML
      and "replace(/^[A-Z][A-Za-z]+:\\s*/" in (SRC / "qml" / "errors.js").read_text())
check("a Confirm nobody answers is let go", "onTriggered: root.submitTimedOut()" in QML)
check("...and nothing on screen says a swap with no answer was not made", "Nothing was sent" not in QML)
check("while a swap is handed over the review can't be put away",
      "closePolicy: root.submitting ? Popup.NoAutoClose" in QML and "onCancelled: if (!root.submitting) close()" in QML)

print("0g. the swap's action is pinned, and no scroll view draws a horizontal bar")
check("the swap form scrolls above a pinned action bar holding Review swap",
      re.search(r'objectName: "swapScroll".*?objectName: "swapActionBar".*?objectName: "swapReason".*?objectName: "swapButton"', QML, re.S) is not None)
check("every scroll view turns its horizontal bar off",
      QML.count("LogosScrollView {"), QML.count("ScrollBar.horizontal.policy: ScrollBar.AlwaysOff"))

print("0h. no reason repeats what a button says, and the Activity tab is its cards")
check("\"Select a token\" is no reason beside Review swap (the Buy button says Select token)",
      '"Select a token"' not in QML)
check("the Activity tab has no explanatory line over its cards",
      "Swaps made from this app" not in QML and '"activityNote"' not in QML)

print("0i. no way out of the Fee sheet with Custom half filled in")
check("the Fee sheet's Done is off while Custom has an empty field",
      re.search(r'objectName: "feeSheetDone".*?enabled: !advanced\.incomplete', QML, re.S) is not None)
check("...and any other close (X, Esc, outside) puts back what the sheet opened with",
      re.search(r'id: feeSheet.*?onOpened: openedWith = advanced\.snapshot\(\)\s*onClosed: if \(advanced\.incomplete\) advanced\.restore\(openedWith\)', QML, re.S) is not None)

print()
print("RESULT:", f"{failures} FAILED" if failures else "ALL PASS")
sys.exit(1 if failures else 0)
