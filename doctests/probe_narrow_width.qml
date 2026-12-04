// A phone's width, LOADED and DRIVEN, with no app, no backend and no shell.
//
// At 290 px, what the view gets in a 390 px Basecamp window beside its sidebar, every screen
// of the app is one column and nothing on it passes the view's right edge, or the edge of the
// bordered box it sits in. Every dialog is a sheet across the bottom, and the account picker
// in a phone-wide window is one too. Widened to 1180 px, none of them is a sheet. The window
// is the view's own, as Basecamp gives each app one, and Theme.viewWidth follows it, as
// Basecamp's ThemeManager sets it.
//
// Not measured: the parts that are logos-evm-tx-kit's (the fee rows in the Fee sheet, and the
// rows of the review). Their value column has no fill width, so it passes the edge on a phone;
// that is the kit's to fix, at its pin in src/qml/kit/VERSION.
import QtQuick
import QtQuick.Controls
import Logos.Theme

Window {
    id: probe
    width: 290
    height: 844
    visible: true

    readonly property int phone: 290
    readonly property int desktop: 1180
    onWidthChanged: Theme.viewWidth = width
    Component.onCompleted: {
        Theme.viewWidth = width
        view.source = Qt.resolvedUrl("../src/qml/UniswapView.qml")
    }

    readonly property string me: "0x8626f6940E2eb28930eFb4CeF49B2d1F2C9C1199"
    readonly property string shellAcct: "0x9858EfFD232B4033E47d90003D41EC34EcaEda94"
    readonly property string usdc: "0x1c7D4B196Cb0C7B01d743Fbc6116a902379C7238"
    readonly property string weth: "0xfFf9976782d46CC05630D1f6eBAb18b2324d6B14"
    readonly property string router: "0x3bFA4769FB09eefC5a80d6E87c3B9C650f7Ae48E"
    readonly property string h0: "0x9a3c00000000000000000000000000000000000000000000000000000000a0a0"
    readonly property string h1: "0x9a3c00000000000000000000000000000000000000000000000000000000a1a1"
    readonly property var ethToken: ({ symbol: "ETH", name: "Ether", decimals: 18, native: true })
    readonly property var usdcToken: ({ symbol: "USDC", name: "USD Coin", decimals: 6, address: usdc, source: "allowlist" })

    property int failures: 0
    function check(label, got, want) {
        var ok = String(got) === String(want)
        if (!ok)
            probe.failures++
        console.log((ok ? "  PASS  " : "  FAIL  ") + label + "   got=" + got + (ok ? "" : "  want=" + want))
    }

    function find(o, name) {
        if (!o)
            return null
        if (o.objectName === name)
            return o
        var kids = o.data !== undefined ? o.data : []
        for (var i = 0; i < kids.length; ++i) {
            var hit = find(kids[i], name)
            if (hit)
                return hit
        }
        // A popup's items are under its contentItem, not in its data.
        if (o.data === undefined && o.contentItem)
            return find(o.contentItem, name)
        return null
    }
    function v() { return view.item }
    function obj(name) { return find(view.item, name) }

    // The logos-evm-tx-kit parts, which this view places and does not lay out.
    readonly property var kitParts: ["swapFeeSummary"]

    // The outermost visible items whose right edge passes `top`'s, or the right edge of the
    // bordered box they sit in. A sideways scroller's content is its own.
    function pastTheEdge(top) {
        var out = []
        function one(it) {
            return String(it).replace(/\(0x.*$/, "").replace(/_QMLTYPE_\d+/, "").replace(/_QML_\d+/, "")
                   + (it.objectName ? " '" + it.objectName + "'" : "")
        }
        // The item, and the nearest named one it sits in.
        function name(it) {
            var p = it.parent
            while (p && !p.objectName)
                p = p.parent
            return one(it) + (p && p !== it ? " in " + one(p) : "")
        }
        // A list view's highlight with no highlight component is an empty item that draws
        // nothing, its width animating to the current row's.
        var empty = []
        function walk(it, limit, box) {
            if (!it || !it.visible || it.width <= 0 || probe.kitParts.indexOf(it.objectName) >= 0
                    || empty.indexOf(it) >= 0)
                return
            if (it.highlightItem !== undefined && it.highlightItem !== null && it.highlight === null)
                empty.push(it.highlightItem)
            var right = it.mapToItem(null, 0, 0).x + it.width
            if (right > limit + 1) {
                out.push(name(it) + " to " + Math.round(right) + " past " + box + " at " + Math.round(limit))
                return
            }
            if (it.contentWidth !== undefined && it.flickableDirection !== undefined && it.contentWidth > it.width + 1)
                return
            // A tab bar fits its tabs itself: the design system's shares its width out, or
            // from DS f202b70 scrolls, which a bare qml cannot run (ItemSizing is C++).
            if (String(it).indexOf("LogosTabBar") === 0)
                return
            var bordered = it.border !== undefined && it.border.width > 0
            for (var i = 0; i < it.children.length; i++)
                walk(it.children[i], bordered ? right : limit, bordered ? name(it) : box)
        }
        walk(top, top.mapToItem(null, 0, 0).x + top.width, "the edge")
        return out
    }
    function fits(label, top) {
        var past = pastTheEdge(top)
        check(label, past.length ? past.join("; ") : "inside", "inside")
    }
    // A popup's own item: its contentItem's parent, which the overlay places.
    function popupItem(p) { return p.contentItem ? p.contentItem.parent : null }

    readonly property var swaps: [{
        requestId: "snd_1", status: "confirmed", timestamp: 1756600000, origin: "uniswap_backend", via: "uniswap_ui_backend",
        hashes: [probe.h0, probe.h1], label: "Swap USDC for ETH on Uniswap V3",
        received: "333100000000000000", receivedDisplay: "0.3331", receivedExact: "0.3331",
        swap: { kind: "swap", symbolIn: "USDC", symbolOut: "ETH", amountIn: "1000000000", decimalsIn: 6,
                amountOut: "333277787035494084", decimalsOut: 18, amountOutMin: "331611398100316613",
                route: { version: "V3", viaWeth: true, hops: [{ fee: 500 }, { fee: 3000 }] } },
        legs: [{ hash: probe.h0, leg: 0, status: "confirmed", label: "Approve USDC for Uniswap", to: probe.usdc,
                 feeWeiDisplay: "0.000046", nativeSymbol: "ETH" },
               { hash: probe.h1, leg: 1, status: "confirmed", label: "Swap USDC for ETH on Uniswap V3", to: probe.router,
                 feeWeiDisplay: "0.00018", nativeSymbol: "ETH" }]
    }, {
        requestId: "snd_2", status: "pending", timestamp: 1756610000, origin: "uniswap_backend", via: "uniswap_ui_backend",
        hashes: [], label: "Swap ETH for USDC",
        swap: { kind: "swap", symbolIn: "ETH", symbolOut: "USDC", amountIn: "250000000000000000", decimalsIn: 18,
                amountOut: "749100000", decimalsOut: 6, amountOutMin: "745354500", route: { version: "V2" } },
        legs: [{ hash: "", leg: 0, status: "pending", label: "Swap ETH for USDC on Uniswap V2", to: probe.router,
                 feeCeilingWeiDisplay: "0.0004", nativeSymbol: "ETH" }]
    }]

    QtObject {
        id: fake
        property string lastError: ""
        property string swapError: ""
        property bool scopedDataFresh: true
        property bool dataLoading: false
        property bool quoteLoading: false
        property bool catalogueLoading: false
        property bool feeTiersLoading: false
        property bool swapPolling: false
        property string activeNetworkJson: JSON.stringify({ chainId: 11155111, name: "Sepolia", nativeSymbol: "ETH", testnet: true })
        property string networksJson: JSON.stringify([
            { chainId: 1, name: "Ethereum", nativeSymbol: "ETH", testnet: false },
            { chainId: 8453, name: "Base", nativeSymbol: "ETH", testnet: false },
            { chainId: 11155111, name: "Sepolia", nativeSymbol: "ETH", testnet: true }])
        property string verifiedProxyJson: JSON.stringify({ ok: true, chainId: 11155111, mode: "off" })
        property string accountsJson: JSON.stringify([probe.me, probe.shellAcct])
        property string selectedAccount: probe.me
        property string accountLabelsJson: "{}"
        property string accountWalletsJson: "{}"
        property string accountRosterJson: JSON.stringify([
            { key: probe.me.toLowerCase(), family: "evm", address: probe.me, path: "m/44'/60'/0'/0/0", label: "Savings",
              wallet: { fingerprint: "73c5da0a", name: "Main" },
              holders: [{ signer: "keystore_module", transport: "keystore", presence: "local", kind: "keystore",
                          requestKinds: ["hash"] }] },
            { key: probe.shellAcct.toLowerCase(), family: "evm", address: probe.shellAcct, path: "m/44'/60'/0'/0/0",
              label: "Travel", wallet: { fingerprint: "9a3c11f0" },
              holders: [{ signer: "keycard_shell_module", transport: "usb", presence: "connected", kind: "keycard_shell",
                          requestKinds: ["evm_transaction", "evm_message"] }] }])
        property string signerWalletsJson: JSON.stringify([
            { seed: "s1", name: "Main", locked: false, kinds: ["keystore"] },
            { seed: "s2", name: "Cold card", locked: true, kinds: ["keycard"] }])
        property string tokensJson: JSON.stringify([probe.ethToken, probe.usdcToken])
        property string balancesJson: JSON.stringify([
            { symbol: "ETH", native: true, display: "1.5", exact: "1.5" },
            { symbol: "USDC", address: probe.usdc, display: "2,500", exact: "2500" }])
        property string balancesRoute: "direct"
        property string catalogueJson: JSON.stringify({ ok: true, chainId: 11155111, total: 812, shown: 3, hasMore: true,
            tokens: [probe.usdcToken,
                     { symbol: "WETH", name: "Wrapped Ether", decimals: 18, address: probe.weth, source: "embedded" },
                     { symbol: "UNI", name: "Uniswap governance token on Sepolia, a long name to see it wrap", decimals: 18,
                       address: "0x1f9840a85d5aF5bf1D1762F925BDADdC4201F984", source: "downloaded" }] })
        property string feeTiersJson: JSON.stringify({ baseFeePerGas: "1000000000", source: "feeHistory",
            tiers: { slow: { maxFeePerGas: "1200000000", maxPriorityFeePerGas: "100000000" },
                     normal: { maxFeePerGas: "1700000000", maxPriorityFeePerGas: "169400000" },
                     fast: { maxFeePerGas: "2600000000", maxPriorityFeePerGas: "1000000000" } } })
        property string quoteJson: "{}"
        property string quoteRequestJson: ""
        property bool quoteStale: false
        property string settingsJson: JSON.stringify({ slippageBps: 50, autoSlippage: true, deadlineMins: 30 })
        property string pendingRequestId: ""
        property string pendingApprovalHandle: ""
        property string lastSwapOutcomeJson: ""
        property string swapsJson: JSON.stringify(probe.swaps)
        property bool sweepingReceipts: false
        property var quoted: []
        function refresh() {}
        function selectAccount(a) { fake.selectedAccount = a }
        function selectNetwork(chainId) {}
        function searchTokens(q) {}
        function loadMoreCatalogue() {}
        function quote(r) { fake.quoted = fake.quoted.concat([r]) }
        function setQuoteAutoRefresh(on) {}
        function setSettings(j) {
            var cur = JSON.parse(fake.settingsJson), ch = JSON.parse(j)
            for (var k in ch) cur[k] = ch[k]
            fake.settingsJson = JSON.stringify(cur)
        }
        function submitSwap(r) {}
        function pollSwap() {}
        function cancelSwap() {}
        function refreshSwaps() {}
        function refreshPending() {}
    }

    // The quote the backend would publish for what the form says now.
    function publishQuote(extra) {
        var q = {
            ok: true, chainId: 11155111, owner: probe.me, from: probe.me,
            amountIn: "1000000000", amountOut: "333277787035494084", amountOutMin: "331611398100316613",
            amountInDisplay: "1000", amountOutDisplay: "0.33327", amountOutExact: "0.333277787035494084",
            amountOutMinDisplay: "0.33161", rate: "0.000333278", rateInverse: "3000.5",
            route: { version: "V3", viaWeth: true, hops: [{ fee: 500 }, { fee: 3000 }] },
            feeBps: 5, priceImpactBps: 2, spender: probe.router, insufficientBalance: false,
            needsApproval: true, approval: "resetThenSet",
            calls: [{ kind: "approve", to: probe.usdc, label: "Approve USDC for Uniswap" },
                    { kind: "swap", to: probe.router, label: "Swap USDC for ETH on Uniswap V3" }],
            fee: { ok: true, feeCeilingWeiDisplay: "0.0004", nativeSymbol: "ETH", feeSource: "eip1559", nonce: 7,
                   maxFeePerGas: "1700000000", maxPriorityFeePerGas: "169400000", gasLimit: 226000,
                   feeCeilingWei: "384200000000000",
                   legs: [{ gasLimit: 46000, label: "Approve USDC for Uniswap" },
                          { gasLimit: 180000, label: "Swap USDC for ETH on Uniswap V3" }] }
        }
        for (var k in extra)
            q[k] = extra[k]
        fake.quoteJson = JSON.stringify(q)
        fake.quoteRequestJson = fake.quoted[fake.quoted.length - 1]
    }
    function fillForm() {
        var sp = obj("swapPage")
        sp.sell = probe.usdcToken
        sp.buy = probe.ethToken
        obj("sellCard").amountText = "1000"
    }

    QtObject {
        id: shell
        signal viewModuleReadyChanged(string moduleName, bool isReady)
        function module(n) { return fake }
        function isViewModuleReady(n) { return true }
        function request(intent, params, cb) {}
    }
    property var logos: shell

    Loader {
        id: view
        anchors.fill: parent
        onStatusChanged: {
            if (status === Loader.Error) {
                console.log("  FAIL  the view did not load")
                Qt.exit(1)
            }
            if (status === Loader.Ready) {
                item.ready = true
                tick.start()
            }
        }
    }

    // Every screen of the inventory at a phone's width: [what, set it up, put it back].
    readonly property var screens: [
        ["Swap, nothing typed", function () { v().selectTab(0) }],
        ["Swap, quoted", function () { probe.fillForm(); probe.publishQuote({}) }],
        ["Swap, a severe price impact, a stale quote and a refusal", function () {
            probe.publishQuote({ priceImpactBps: 740 })
            fake.quoteStale = true
            fake.swapError = "tx_sender_module: the account's balance does not cover the fee ceiling at this tier"
        }, function () { fake.quoteStale = false; fake.swapError = ""; probe.publishQuote({}) }],
        ["Swap max from ether", function () {
            var sp = obj("swapPage")
            sp.sell = probe.ethToken
            sp.buy = probe.usdcToken
            obj("sellCard").amountText = ""
            sp.setSwapMax(true)
        }, function () { obj("swapPage").setSwapMax(false); probe.fillForm(); probe.publishQuote({}) }],
        ["a one-at-a-time account, verification blocking, a read error and an intent note", function () {
            fake.selectedAccount = probe.shellAcct
            fake.verifiedProxyJson = JSON.stringify({ ok: true, chainId: 11155111, mode: "required", state: "syncing",
                usable: false, blocking: true, action: "open_verified_proxy",
                message: "Verified routing is required for Sepolia, but the proxy is still syncing." })
            fake.lastError = "eth_rpc: the endpoint for chain 11155111 answered 429 Too Many Requests"
            v().intentNote = "No app on this device manages token lists."
        }, function () {
            fake.selectedAccount = probe.me
            fake.verifiedProxyJson = JSON.stringify({ ok: true, chainId: 11155111, mode: "off" })
            fake.lastError = ""
            v().intentNote = ""
        }],
        ["Activity", function () { v().selectTab(1) }],
        ["a swap's own screen", function () { v().openSwapDetail("snd_1") }, function () { v().back() }],
        ["Activity, empty", function () { fake.swapsJson = "[]" }, function () { fake.swapsJson = JSON.stringify(probe.swaps) }],
        ["Settings", function () { v().selectTab(2) }],
        ["Settings, a custom high slippage", function () {
            fake.setSettings(JSON.stringify({ autoSlippage: false, slippageBps: 300 }))
        }, function () { fake.setSettings(JSON.stringify({ autoSlippage: true, slippageBps: 50 })) }],
        ["every wallet locked", function () {
            v().selectTab(0)
            fake.accountsJson = "[]"
            fake.signerWalletsJson = JSON.stringify([{ seed: "s1", name: "Main", locked: true, kinds: ["keystore"] },
                                                     { seed: "s2", name: "Cold card", locked: true, kinds: ["keycard"] }])
            v().unlockNote = "No app on this device unlocks wallets."
        }, function () { v().unlockNote = "" }],
        ["no wallet at all", function () { fake.signerWalletsJson = "[]" }, function () {
            fake.signerWalletsJson = JSON.stringify([{ seed: "s1", name: "Main", locked: false, kinds: ["keystore"] },
                                                     { seed: "s2", name: "Cold card", locked: true, kinds: ["keycard"] }])
            fake.accountsJson = JSON.stringify([probe.me, probe.shellAcct])
            probe.fillForm()
            probe.publishQuote({})
        }]
    ]

    // The dialogs: [objectName, open it, close it]. A dialog bound to the state it shows is
    // opened by that state. The help is the design system's LogosInfoButton's dialog.
    readonly property var dialogs: [
        ["networkSheet", function (d) { d.open() }, function (d) { d.close() }],
        ["feeSheet", function (d) { d.open(); obj("feeOverrides").prefill() },
                     function (d) { obj("feeOverrides").clear(); d.close() }],
        ["slippageSheet", function (d) { d.open() }, function (d) { d.close() }],
        ["tokenPicker", function (d) { obj("swapPage").picking = "buy"; d.open() }, function (d) { d.close() }],
        ["reviewDialog", function (d) { d.open() }, function (d) { d.close() }],
        ["pendingDialog", function (d) { fake.pendingRequestId = "snd_3"; fake.swapPolling = true },
                          function (d) { fake.pendingRequestId = ""; fake.swapPolling = false }],
        ["swapOutcomeDialog", function (d) {
            fake.lastSwapOutcomeJson = JSON.stringify({ status: "broadcast", hash: probe.h1, hashes: [probe.h0, probe.h1] })
        }, function (d) { v().dismissOutcome() }],
        ["appHelp", function (d) { d.open() }, function (d) { d.close() }]
    ]
    function dialogOf(name) { var o = obj(name); return o && o.dialogItem !== undefined ? o.dialogItem : o }
    // The dialogs as wide as their content on a desktop, as they were before they were sheets.
    readonly property var contentWide: ["pendingDialog", "swapOutcomeDialog"]
    property real steadyFrom: 0
    // The kit's dialog: its rows are not measured here (see the top of this file).
    readonly property var kitDialogs: ["reviewDialog"]

    // The dropdowns: [objectName, the tab it is on].
    readonly property var menus: [["accountPicker", 0]]
    function openMenu(m) { m.popup.open() }
    function closeMenu(m) { m.popup.close() }

    // Phases, each a tick apart so the layouts settle: a screen is set up on one tick and
    // measured on the next.
    property var queue: []
    function plan() {
        var q = []
        q.push(function () { console.log(""); console.log("at " + probe.phone + " px, every screen is one column inside the view") })
        probe.screens.forEach(function (s) {
            q.push(function () { s[1]() })
            q.push(function () {
                fits(s[0] + ": nothing passes the edge", view.item)
                if (s.length > 2)
                    s[2]()
            })
        })
        q.push(function () { v().selectTab(0); console.log(""); console.log("every dialog is a sheet that fits the phone") })
        probe.dialogs.forEach(function (e) {
            q.push(function () { e[1](obj(e[0])) })
            q.push(function () {
                var d = dialogOf(e[0])
                check(e[0] + " is a sheet", d.sheet, true)
                check("...across the window", d.width, probe.width)
                if (probe.kitDialogs.indexOf(e[0]) < 0)
                    fits("...and nothing in it passes its edge", popupItem(d))
                e[2](obj(e[0]))
            })
        })
        q.push(function () { console.log(""); console.log("in a phone-wide window the account picker is a sheet") })
        probe.menus.forEach(function (e) {
            q.push(function () { v().selectTab(e[1]); openMenu(obj(e[0])) })
            q.push(function () {
                var m = obj(e[0])
                check(e[0] + " is a sheet", m.sheet, true)
                fits("...and nothing in it passes its edge", popupItem(m.popup))
                closeMenu(m)
            })
        })
        q.push(function () {
            console.log(""); console.log("widened to " + probe.desktop + " px, they are not sheets")
            probe.width = probe.desktop
        })
        probe.dialogs.forEach(function (e) {
            q.push(function () { e[1](obj(e[0])) })
            q.push(function () {
                var d = dialogOf(e[0])
                check(e[0] + " is not a sheet", d.sheet, false)
                // As before it could be a sheet: as wide as what it says, the button under it.
                if (probe.contentWide.indexOf(e[0]) >= 0)
                    check("...and as wide as its content", Math.abs(d.width - d.implicitWidth) <= 1, true)
                if (e[0] === "pendingDialog")
                    check("...Cancel swap at its start",
                          Math.round(find(d.contentItem, "cancelSwapButton").mapToItem(d.contentItem, 0, 0).x), 0)
                e[2](obj(e[0]))
            })
        })
        // The waiting dialog keeps its height as a poll starts and ends, on a desktop and on a
        // phone, so it doesn't jump while the person reads it.
        ;[probe.desktop, probe.phone].forEach(function (w) {
            q.push(function () { probe.width = w; fake.swapPolling = false; fake.pendingRequestId = "snd_9" })
            q.push(function () { probe.steadyFrom = dialogOf("pendingDialog").height; fake.swapPolling = true })
            q.push(function () {
                check("at " + w + " px the waiting dialog keeps its height while sending",
                      dialogOf("pendingDialog").height, probe.steadyFrom)
                fake.swapPolling = false; fake.pendingRequestId = ""
            })
        })
        q.push(function () { probe.width = probe.desktop })
        probe.menus.forEach(function (e) {
            q.push(function () { v().selectTab(e[1]); openMenu(obj(e[0])) })
            q.push(function () {
                check(e[0] + " is not a sheet", obj(e[0]).sheet, false)
                closeMenu(obj(e[0]))
            })
        })
        q.push(function () { v().selectTab(0) })
        q.push(function () { fits("and Swap, widened, is inside the view", view.item) })
        return q
    }
    property bool planned: false
    Timer {
        id: tick
        interval: 250
        repeat: true
        onTriggered: {
            if (!probe.planned) {
                probe.planned = true
                probe.queue = probe.plan()
            }
            if (probe.queue.length === 0) {
                stop()
                console.log("")
                console.log(probe.failures ? "RESULT: " + probe.failures + " FAILED" : "RESULT: ALL PASS")
                Qt.exit(probe.failures ? 1 : 0)
                return
            }
            var step = probe.queue.shift()
            try { step() } catch (e) { probe.failures++; console.log("  FAIL  " + e) }
        }
    }
}
