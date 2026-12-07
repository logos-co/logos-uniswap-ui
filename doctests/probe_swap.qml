// The Swap page, LOADED and DRIVEN, with no app and no backend.
//
// The C++ tables beside this run every rule that is a pure function over a reply. What they
// cannot reach is what the BUTTON says for a given form and quote, and what the cards and the
// rows render — bindings, which only evaluating them can check. So this stands the view up
// under an offscreen Qt with a fabricated backend and asserts what it SAYS.
//
// The fake backend is a QtObject: a write to its properties notifies, and half of this file
// MOVES a published property and watches the view react.
import QtQuick

Item {
    id: probe
    width: 1000
    height: 900

    readonly property string me: "0x8626f6940E2eb28930eFb4CeF49B2d1F2C9C1199"
    readonly property string usdc: "0x1c7D4B196Cb0C7B01d743Fbc6116a902379C7238"
    readonly property string weth: "0xfFf9976782d46CC05630D1f6eBAb18b2324d6B14"
    readonly property string router: "0x3bFA4769FB09eefC5a80d6E87c3B9C650f7Ae48E"

    property int failures: 0
    function check(label, got, want) {
        var ok = String(got) === String(want)
        if (!ok) probe.failures++
        console.log((ok ? "  PASS  " : "  FAIL  ") + label + "   got=" + got + (ok ? "" : "  want=" + want))
    }
    function find(o, name) {
        if (!o) return null
        if (o.objectName === name) return o
        var kids = o.data !== undefined ? o.data : []
        for (var i = 0; i < kids.length; ++i) {
            var hit = find(kids[i], name)
            if (hit) return hit
        }
        return null
    }
    // Whether an item sits somewhere inside another.
    function within(item, ancestor) {
        for (var p = item; p; p = p.parent)
            if (p === ancestor) return true
        return false
    }
    function node(name) {
        return find(view.item, name) || ({ text: "<missing>", visible: "<missing>", enabled: "<missing>", value: "<missing>" })
    }
    // Visible primary LogosButtons under an item: a LogosButton is what has both a variant and a labelItem.
    function primaries(o) {
        if (!o || o.visible === false) return 0
        var n = (o.variant === 0 && o.labelItem !== undefined) ? 1 : 0
        var kids = o.data !== undefined ? o.data : []
        for (var i = 0; i < kids.length; ++i) n += primaries(kids[i])
        return n
    }
    // Items under o whose text holds the phrase, visible or not.
    function textsContaining(o, phrase) {
        if (!o) return 0
        var n = (typeof o.text === "string" && o.text.indexOf(phrase) >= 0) ? 1 : 0
        var kids = o.data !== undefined ? o.data : []
        for (var i = 0; i < kids.length; ++i) n += textsContaining(kids[i], phrase)
        return n
    }
    function networkSheetOpen() { probe.find(view.item, "networkSheet").open() }
    function inDialog(dialogName, name) {
        var d = find(view.item, dialogName)
        var hit = (d && d.contentItem) ? find(d.contentItem, name) : null
        return hit || ({ text: "<missing>", visible: "<missing>", value: "<missing>" })
    }
    // Typing, as a person does: through the input, so the field's binding to the setting stays.
    function typeInto(f, t) { var i = f.textInput; i.remove(0, i.length); i.insert(0, t) }
    function inFee(name) { return inDialog("feeSheet", name) }
    function inSlippage(name) { return inDialog("slippageSheet", name) }

    readonly property var ethToken: ({ symbol: "ETH", name: "Ether", decimals: 18, native: true })
    readonly property var usdcToken: ({ symbol: "USDC", name: "USD Coin", decimals: 6, address: probe.usdc, source: "allowlist" })

    property var requests: []
    property var logos: ({
        module: function (n) { return fake }, isViewModuleReady: function (n) { return true },
        request: function (intent, params, cb) { var r = probe.requests; r.push({ intent: intent, params: params }); probe.requests = r }
    })

    // What the backend's quote pipeline was asked, so the request the form describes can be
    // asserted rather than inferred.
    property var quoted: []
    property var networkPicks: []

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
        property bool swapSubmitting: false
        property bool swapSubmitUnknown: false
        property string activeNetworkJson: JSON.stringify({ chainId: 11155111, name: "Sepolia", nativeSymbol: "ETH", testnet: true })
        property string networksJson: "[]"
        property string verifiedProxyJson: JSON.stringify({ ok: true, chainId: 11155111, mode: "off" })
        property string accountsJson: JSON.stringify([probe.me])
        property string selectedAccount: probe.me
        property string accountLabelsJson: "{}"
        property string accountWalletsJson: "{}"
        property string tokensJson: JSON.stringify([probe.ethToken, probe.usdcToken])
        property string balancesJson: JSON.stringify([
            { symbol: "ETH", native: true, display: "1.5", exact: "1.5" },
            { symbol: "USDC", address: probe.usdc, display: "2500", exact: "2500" }])
        property string balancesRoute: "direct"
        property string catalogueJson: ""
        property string feeTiersJson: JSON.stringify({ source: "eip1559" })
        property string quoteJson: "{}"
        property string quoteRequestJson: ""
        property bool quoteStale: false
        property string settingsJson: JSON.stringify({ slippageBps: 50, autoSlippage: true, deadlineMins: 30 })
        property string pendingRequestId: ""
        property string pendingApprovalHandle: ""
        property string lastSwapOutcomeJson: ""
        property string swapsJson: JSON.stringify([{
            requestId: "snd_1", status: "confirmed", timestamp: 1756600000, origin: "uniswap_backend", via: "uniswap_ui",
            hashes: ["0xa0", "0xa1"], label: "Swap USDC for ETH on Uniswap V3",
            // Settled after EIP-7708: the router's ether to the account is logged, and the
            // backend reads what arrived off it. Not the quote.
            received: "333100000000000000", receivedDisplay: "0.3331", receivedExact: "0.3331",
            swap: { kind: "swap", symbolIn: "USDC", symbolOut: "ETH", amountIn: "1000000000", decimalsIn: 6,
                    amountOut: "333277787035494084", decimalsOut: 18, amountOutMin: "331611398100316613",
                    route: { version: "V3", viaWeth: false, hops: [{ fee: 500 }] } },
            legs: [{ hash: "0xa0", leg: 0, status: "confirmed", label: "Approve USDC for Uniswap", to: probe.usdc },
                   { hash: "0xa1", leg: 1, status: "confirmed", label: "Swap USDC for ETH on Uniswap V3", to: probe.router }]
        }])
        property bool sweepingReceipts: false
        function refresh() {}
        function selectAccount(a) {}
        function selectNetwork(chainId) { var l = probe.networkPicks; l.push(chainId); probe.networkPicks = l }
        function searchTokens(q) {}
        function loadMoreCatalogue() {}
        function quote(r) { var l = probe.quoted; l.push(r); probe.quoted = l }
        function setQuoteAutoRefresh(on) {}
        // As the backend: a change merges into the published settings, which both copies read.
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

    // A quote the backend would publish for 1000 USDC -> ETH, paired with the request the
    // form describes RIGHT NOW.
    function publishQuote(extra) {
        var r = probe.quoted[probe.quoted.length - 1]
        var q = {
            ok: true, chainId: 11155111, owner: probe.me, from: probe.me,
            amountIn: "1000000000", amountOut: "333277787035494084", amountOutMin: "331611398100316613",
            amountInDisplay: "1000", amountOutDisplay: "0.33327", amountOutExact: "0.333277787035494084",
            amountOutMinDisplay: "0.33161", rate: "0.000333278", rateInverse: "3000.5",
            route: { version: "V3", viaWeth: false, hops: [{ tokenIn: probe.usdc, tokenOut: probe.weth, fee: 500 }] },
            feeBps: 5, priceImpactBps: 2, gasLimitHint: 235000, spender: probe.router,
            balanceIn: "2500000000", balanceInDisplay: "2500", insufficientBalance: false,
            needsApproval: true, approval: "set",
            calls: [{ kind: "approve", to: probe.usdc, label: "Approve USDC for Uniswap" },
                    { kind: "swap", to: probe.router, label: "Swap USDC for ETH on Uniswap V3" }],
            fee: { ok: true, feeCeilingWeiDisplay: "0.0004", nativeSymbol: "ETH", feeSource: "eip1559", nonce: 7,
                   maxFeePerGas: "1700000000", maxPriorityFeePerGas: "169400000", gasLimit: 226000,
                   legs: [{ gasLimit: 46000, label: "Approve USDC for Uniswap" },
                          { gasLimit: 180000, label: "Swap USDC for ETH on Uniswap V3" }] }
        }
        for (var k in extra) q[k] = extra[k]
        // As the sender does: a limit the request carries is used verbatim, only a null one is
        // estimated. Without this echo the probe can't see a UI that sends its prefilled limits.
        var asked = r ? (JSON.parse(r).gasLimits || []) : []
        var legs = q.fee && q.fee.legs
        if (legs) for (var i = 0; i < legs.length; ++i)
            if (asked[i] !== null && asked[i] !== undefined && String(asked[i]).length) legs[i].gasLimit = Number(asked[i])
        if (q.fee && legs && legs.length === 1 && asked[0]) q.fee.gasLimit = Number(asked[0])
        fake.quoteJson = JSON.stringify(q)
        fake.quoteRequestJson = r
    }

    Loader {
        id: view
        anchors.fill: parent
        onStatusChanged: {
            if (status === Loader.Error) { console.log("  FAIL  the view did not load"); Qt.exit(1) }
            if (status !== Loader.Ready) return
            item.ready = true
            settle.start()
        }
    }
    Component.onCompleted: view.source = Qt.resolvedUrl("../src/qml/UniswapView.qml")

    Timer {
        id: settle
        interval: 300
        onTriggered: {
            var v = view.item
            console.log("the layout: the design system's page margin, and a centred column of 560")
            check("the tabs run the page's width, inside a 40px desktop margin", probe.node("tabs").width, 1000 - 2 * 40)
            check("the content column is capped at 560", probe.node("nav").width, 560)
            check("...and centred", probe.node("nav").x, (1000 - 2 * 40 - 560) / 2)

            console.log("")
            console.log("the network chip names this app's chain and opens the Network sheet")
            fake.networksJson = JSON.stringify([
                { chainId: 1, name: "Ethereum", nativeSymbol: "ETH", testnet: false },
                { chainId: 11155111, name: "Sepolia", nativeSymbol: "ETH", testnet: true }
            ])
            fake.activeNetworkJson = JSON.stringify(
                { chainId: 1, name: "Ethereum", nativeSymbol: "ETH", testnet: false })
            check("the chip names the chain", probe.node("chainChip").text, "Ethereum")
            check("...its row in the sheet is the one ticked", probe.inDialog("networkSheet", "networkRow_1").checked, true)
            check("...and no other", probe.inDialog("networkSheet", "networkRow_11155111").checked, false)
            probe.inDialog("networkSheet", "networkRow_11155111").clicked()
            check("a row asks the backend for its chain", JSON.stringify(probe.networkPicks), JSON.stringify([11155111]))
            fake.activeNetworkJson = JSON.stringify(
                { chainId: 11155111, name: "Sepolia", nativeSymbol: "ETH", testnet: true })
            check("the chip follows the published chain, saying it is a testnet", probe.node("chainChip").text, "Sepolia (testnet)")
            check("...and so does the sheet", probe.inDialog("networkSheet", "networkRow_11155111").checked, true)
            fake.networksJson = JSON.stringify([
                { chainId: 11155111, name: "Sepolia", nativeSymbol: "ETH", testnet: true }
            ])

            console.log("")
            console.log("a blocking verdict says what to do, for every action eth_rpc sends")
            var actions = ["wait", "install_or_load", "open_verified_proxy", "restart_or_reload"]
            for (var ai = 0; ai < actions.length; ++ai) {
                fake.verifiedProxyJson = JSON.stringify({ ok: true, chainId: 11155111, mode: "required",
                                                          blocking: true, action: actions[ai], message: "blocked" })
                check(actions[ai] + " has a hint", probe.node("verifiedBannerAction").text !== "", true)
            }
            fake.verifiedProxyJson = JSON.stringify({ ok: true, chainId: 11155111, mode: "off" })
            check("...and the banner goes when the verdict stops blocking", probe.node("verifiedBanner").visible, false)

            console.log("")
            console.log("the button says what is missing, in Uniswap's own order")
            var page = probe.find(v, "swapPage")
            check("the network coin is seeded as the sell side", page.sellSymbol, "ETH")
            check("the button keeps its name", probe.node("swapButton").text, "Review swap")
            check("nothing to buy yet: no reason beside it, the Buy button already says Select token",
                  probe.node("swapReason").text + "/" + probe.node("swapReason").visible, "/false")
            check("...nor is \"Select a token\" a reason in any state", v.swapReason("selectToken"), "")
            check("...and is disabled", probe.node("swapButton").enabled, false)

            console.log("")
            console.log("the Fee sheet's Custom before any quote: the tier's fees, Done held until all four are in")
            var early = probe.find(v, "feeSheet")
            var tiersBefore = fake.feeTiersJson
            fake.feeTiersJson = JSON.stringify({ source: "eip1559", baseFeePerGas: "1000000000",
                tiers: { slow: { maxFeePerGas: "1200000000", maxPriorityFeePerGas: "100000000" },
                         normal: { maxFeePerGas: "1700000000", maxPriorityFeePerGas: "200000000" },
                         fast: { maxFeePerGas: "2500000000", maxPriorityFeePerGas: "500000000" } } })
            early.open()
            var earlyDone = early.rightActions[0]
            check("a tier on, Done free", probe.inFee("tierNormal").checked + "/" + earlyDone.enabled, "true/true")
            probe.inFee("tierCustom").clicked()
            check("Custom with no quote: max and priority fee from Market's fee_module figures",
                  probe.inFee("maxFeeField").text + " / " + probe.inFee("maxPriorityFeeField").text, "1.7 / 0.2")
            check("...gas limit and nonce empty, nothing has priced them",
                  "[" + probe.inFee("gasLimitField").text + "][" + probe.inFee("nonceField").text + "]", "[][]")
            check("Done is held while Custom has an empty field", earlyDone.enabled, false)
            check("...the reason under the fields", probe.inFee("customIncompleteNote").visible + " " + probe.inFee("customIncompleteNote").text,
                  "true Fill in the fees and the gas limit, or pick Low, Market or Fast")
            check("...and why two of them are empty", probe.inFee("customNeedsQuoteNote").visible + " " + probe.inFee("customNeedsQuoteNote").text,
                  "true Pick both tokens to get a quote first")
            early.reject()
            check("Esc or the X with Custom incomplete: the sheet closes", early.visible, false)
            check("...back on the tier it had, the fields emptied", probe.inFee("tierCustom").checked + "/" + probe.inFee("tierNormal").checked
                  + " [" + probe.inFee("maxFeeField").text + "]", "false/true []")
            check("...and the line reads the tier, not Custom", probe.node("feeSummary").text.indexOf("Fee: Market"), 0)
            early.open()
            probe.inFee("tierCustom").clicked()
            early.close()
            check("closed any other way, the same", probe.inFee("tierCustom").checked + "/" + probe.inFee("tierNormal").checked, "false/true")
            early.open()
            probe.inFee("tierCustom").clicked()
            probe.typeInto(probe.inFee("gasLimitField"), "200000")
            check("the gas limit typed by hand: Done is free, the nonce is optional", earlyDone.enabled, true)
            check("...the nonce left empty, its placeholder says so", "[" + probe.inFee("nonceField").text + "]", "[]")
            probe.typeInto(probe.inFee("nonceField"), "3")
            check("a nonce typed too: Done still free, the notes gone", earlyDone.enabled + " " + probe.inFee("customIncompleteNote").visible
                  + " " + probe.inFee("customNeedsQuoteNote").visible, "true false false")
            earlyDone.clicked()
            check("...and Done keeps that Custom", early.visible + " " + probe.node("feeSummary").text, "false Fee: Custom ≤ 1.7 gwei")
            early.open()
            probe.typeInto(probe.inFee("maxPriorityFeeField"), "")
            check("a field emptied by hand holds Done, with no quote to wait on now",
                  earlyDone.enabled + " " + probe.inFee("customIncompleteNote").visible + " " + probe.inFee("customNeedsQuoteNote").visible,
                  "false true false")
            early.reject()
            check("Esc puts back the whole Custom it opened with", probe.inFee("tierCustom").checked + " "
                  + probe.inFee("maxPriorityFeeField").text + " " + probe.inFee("gasLimitField").text + " " + probe.inFee("nonceField").text,
                  "true 0.2 200000 3")
            early.open()
            probe.inFee("tierNormal").clicked()
            earlyDone.clicked()
            check("a tier and Done leave Custom", probe.inFee("tierCustom").checked + " [" + probe.inFee("nonceField").text + "]", "false []")
            fake.feeTiersJson = tiersBefore

            console.log("")
            console.log("the two cards read alike, and only the page's action is primary")
            check("no token to buy: its button is secondary", probe.node("buyTokenButton").variant, 1)
            check("...and says what it does", probe.node("buyTokenButton").text, "Select token")
            check("a fresh open buys nothing: not the sell token again", page.buy, null)
            // The balance line is the theme's secondary text.
            check("...its label grey, a choice still to make", String(probe.node("buyTokenButton").labelItem.color),
                  String(probe.node("sellBalance").color))
            check("...while a picked token reads in full", String(probe.node("sellTokenButton").labelItem.color) !==
                  String(probe.node("sellBalance").color), true)
            check("the token button is as tall as the amount field", probe.node("sellTokenButton").height,
                  probe.node("sellAmountField").height)
            var tb = probe.node("sellTokenButton")
            check("...its padding split evenly above and below", tb.topPadding, tb.bottomPadding)
            check("...so the ticker sits on its centre line",
                  Math.abs(tb.labelItem.mapToItem(tb, 0, tb.labelItem.height / 2).y - tb.height / 2) <= 1, true)
            check("...and so does the triangle",
                  Math.abs(tb.trailingIconItem.mapToItem(tb, 0, tb.trailingIconItem.height / 2).y - tb.height / 2) <= 1, true)
            check("the Buy amount is a field too, read-only",probe.node("buyAmountField").readOnly, true)
            check("the balance under the Sell field", probe.node("sellBalance").text, "Balance: 1.5")
            fake.selectedAccount = ""
            check("no account picked: the balance line says why it is empty", probe.node("sellBalance").text,
                  "Pick an account to see the balance")
            check("...and the reason beside the button asks for one", probe.node("swapReason").text, "Pick an account")
            check("...and no Swap max without an account", probe.node("sellMaxSwitch").visible, false)
            check("...nor the Max button it replaced", probe.node("sellMaxButton").visible, "<missing>")
            fake.selectedAccount = probe.me
            check("the flip control is a 36px button", probe.node("flipButton").size, 36)
            check("...its arrow in the full text colour, not a faint grey",
                  String(probe.node("flipButton").iconColor), String(probe.node("appTitle").color))
            check("...a down arrow drawn upright, not a rotated chevron",
                  String(probe.node("flipButton").iconSource).indexOf("arrow-down.svg") > 0
                  && probe.node("flipButton").iconImage.rotation === 0, true)
            check("...not a flat ghost", probe.node("flipButton").flat, false)
            page.selectToken("buy", probe.usdcToken)
            probe.node("flipButton").clicked()
            check("a flip swaps the sides", page.sellSymbol + "/" + page.buySymbol, "USDC/ETH")
            probe.node("flipButton").clicked()
            check("...and back", page.sellSymbol + "/" + page.buySymbol, "ETH/USDC")
            check("a pair with no amount asks for one", probe.node("swapReason").text, "Enter an amount")
            page.selectToken("buy", probe.ethToken)
            check("picking the sell side's token to buy swaps the two, never ETH/ETH", page.sellSymbol + "/" + page.buySymbol, "USDC/ETH")
            page.selectToken("sell", probe.ethToken)
            check("...and the same from the other side", page.sellSymbol + "/" + page.buySymbol, "ETH/USDC")
            check("the same token twice is still refused, should one ever reach the form",
                  v.swapReason(v.swapState(true, probe.ethToken, probe.ethToken, "1", {}, false, "", false, false)),
                  "Choose two different tokens")
            page.buy = null
            probe.node("flipButton").clicked()
            check("a flip with nothing to buy leaves the sell side open", page.sell, null)
            fake.tokensJson = JSON.stringify([probe.ethToken, probe.usdcToken]) + " "
            check("...and a token refresh seeds it with another token than the one bought",
                  page.sellSymbol + "/" + page.buySymbol, "USDC/ETH")
            page.selectToken("sell", probe.ethToken)
            page.selectToken("buy", probe.usdcToken)

            console.log("")
            console.log("1000 USDC for ETH: the form describes a request and the backend prices it")
            page.selectToken("sell", probe.usdcToken)
            page.selectToken("buy", probe.ethToken)
            var sellField = probe.node("sellAmountField")
            sellField.text = "1000"
            fake.quoteLoading = true
            check("the reason says it is pricing", probe.node("swapReason").text, "Pricing…")
            var req = JSON.parse(probe.quoted[probe.quoted.length - 1])
            check("the request names the account", req.from, probe.me)
            check("...the input as its contract", req.tokenIn, probe.usdc)
            check("...ether as ETH", req.tokenOut, "ETH")
            check("...the amount in token units, untouched", req.amountUnits, "1000")
            check("...the input's decimals", req.decimalsIn, 6)
            check("...the default slippage", req.slippageBps, 50)
            check("...and the default deadline", req.deadlineMins, 30)
            fake.quoteLoading = false
            probe.publishQuote({})
            check("the buy card shows the quoted output", probe.node("buyAmountField").text, "0.33327")
            check("the rate line", probe.node("rateLine").text, "1 USDC = 0.000333278 ETH")
            check("the minimum received", probe.node("minReceivedRow").value, "0.33161 ETH")
            check("the price impact, as a percentage", probe.node("impactRow").value, "0.02%")
            check("the route", probe.node("routeRow").value, "Uniswap V3 0.05%")
            check("the pool fee", probe.node("feeTierRow").value, "0.05%")
            check("the approval, said before it is asked", probe.node("approvalRow").value, "Approve USDC first")
            check("the fee is a ceiling, never a price", probe.inFee("feeRow").value, "at most 0.0004 ETH (Market)")
            check("priced: no reason beside the button", probe.node("swapReason").text, "")
            check("...enabled", probe.node("swapButton").enabled, true)

            console.log("")
            console.log("one summary line under the quote: the fee and the slippage, each with a pencil")
            var feeCard = probe.node("feeCard"), quoteCard = probe.node("quoteCard")
            check("the line is framed, under the quote", feeCard.y > quoteCard.y && feeCard.background !== null, true)
            check("it reads the tier and what it pays per gas", probe.node("feeSummary").text, "Fee: Market ≤ 1.7 gwei")
            check("...and the slippage mode and figure", probe.node("slippageSummary").text, "Max slippage: Auto 0.5%")
            check("the fee pencil is a small icon button", probe.node("feeEditButton").size + "/" + probe.node("feeEditButton").flat, "32/true")
            check("...the design's pencil", String(probe.node("feeEditButton").iconSource).indexOf("edit.svg") > 0, true)
            check("...saying what it does", probe.node("feeEditButton").tip, "Change the fee")
            check("...and so does the slippage one", probe.node("slippageEditButton").tip, "Change max slippage")
            check("no Advanced box on the Swap tab any more", probe.node("swapAdvancedToggle").visible, "<missing>")
            check("...nor the tier radios", probe.node("tierNormal").visible, "<missing>")
            check("the line is one row at this width", feeCard.contentItem.height < 2 * probe.node("feeEditButton").height + 4, true)

            console.log("")
            console.log("the fee pencil opens the Fee sheet: the tiers, the sender's figures, the overrides")
            var feeSheet = probe.find(v, "feeSheet")
            check("closed to begin with", feeSheet.visible, false)
            probe.node("feeEditButton").clicked()
            check("the pencil opens it", feeSheet.visible, true)
            check("...titled Fee", feeSheet.title, "Fee")
            check("...holding back the page's error line", v.sheetUp, true)
            check("each call's gas limit", probe.inFee("gasLimitRow").value, "46000 + 180000")
            check("the max fee, in gwei", probe.inFee("maxFeeRow").value, "1.7 gwei")
            check("the nonces the two calls take", probe.inFee("nonceRow").value, "7, 8")
            check("the network fee ceiling", probe.inFee("feeRow").value, "at most 0.0004 ETH (Market)")
            probe.publishQuote({ fee: { ok: true, maxFeePerGas: "1700000000", maxPriorityFeePerGas: "1" } })
            check("no empty \"Network fee —\" row while the quote names no ceiling", probe.inFee("feeRow").visible, false)
            probe.publishQuote({})
            check("...and it is back with one", probe.inFee("feeRow").visible, true)
            check("the fee basis", probe.inFee("feeSourceLabel").text, "Fee basis: eip1559")
            check("Market is the tier on", probe.inFee("tierNormal").checked, true)
            check("...a radio, not a second primary button", probe.inFee("tierNormal").variant, undefined)
            var low = probe.inFee("tierSlow")
            check("an unselected ring stands off the sheet: its fill is not the sheet's",
                  String(low.indicatorItem.color) !== String(feeSheet.backgroundColor), true)
            check("...and its ring is the tertiary grey, not the sheet's border",
                  String(low.indicatorItem.border.color) !== String(feeSheet.borderColor)
                  && String(low.indicatorItem.border.color) === String(low.borderColor), true)
            check("no estimate where fee_module named none", probe.inFee("tierSlowEstimate").visible, false)
            check("...but the chosen tier reads the live quote, the same figure as Max fee",
                  probe.inFee("tierNormalEstimate").text, "≤ 1.7 gwei")
            check("a fourth radio, Custom", probe.inFee("tierCustom").text, "Custom")
            check("...off while a tier is on, its fields hidden, and no bare Advanced box",
                  probe.inFee("tierCustom").checked + "/" + probe.inFee("maxFeeField").visible + "/"
                  + probe.inFee("advancedToggle").visible, "false/false/<missing>")
            fake.feeTiersJson = JSON.stringify({ source: "eip1559", baseFeePerGas: "1000000000",
                tiers: { slow: { maxFeePerGas: "1200000000" }, normal: { maxFeePerGas: "1700000000" },
                         fast: { maxFeePerGas: "2500000000" } } })
            check("Low's ceiling per gas", probe.inFee("tierSlowEstimate").text, "≤ 1.2 gwei")
            check("Market's", probe.inFee("tierNormalEstimate").text, "≤ 1.7 gwei")
            check("Fast's", probe.inFee("tierFastEstimate").text, "≤ 2.5 gwei")
            console.log("")
            console.log("Sepolia as fee_module saw it: a 15 wei base fee, tips of 2 wei or about 1 gwei")
            fake.feeTiersJson = JSON.stringify({ ok: true, chainId: 11155111, baseFeePerGas: "15", source: "feeHistory",
                tiers: { slow: { maxFeePerGas: "34", maxPriorityFeePerGas: "4" },
                         normal: { maxFeePerGas: "34", maxPriorityFeePerGas: "4" },
                         fast: { maxFeePerGas: "1000000032", maxPriorityFeePerGas: "999999987" } } })
            probe.publishQuote({ fee: { ok: true, feeCeilingWeiDisplay: "0.0001", nativeSymbol: "ETH", feeSource: "feeHistory",
                                        maxFeePerGas: "550000030", maxPriorityFeePerGas: "550000000", gasLimit: 226000 } })
            check("a few wei reads as under a hundredth of a gwei, not 0.000000034", probe.inFee("tierSlowEstimate").text, "< 0.01 gwei")
            check("the chosen tier is the quote's, matching Max fee below it", probe.inFee("tierNormalEstimate").text, "≤ 0.55 gwei")
            check("...which says the exact figure", probe.inFee("maxFeeRow").value, "0.55000003 gwei")
            check("...and so does the summary line", probe.node("feeSummary").text, "Fee: Market ≤ 0.55 gwei")
            check("a gwei and 32 wei reads as at most 1 gwei", probe.inFee("tierFastEstimate").text, "≤ 1 gwei")
            check("three significant digits, rounded up past a tenth of a percent", v.gweiCeiling("1234567890"), "≤ 1.24 gwei")
            check("...and kept when the rounding is a hair under", v.gweiCeiling("1230000500"), "≤ 1.23 gwei")
            check("a fee the user set leaves the chosen tier on fee_module's figure",
                  (function () { probe.publishQuote({ fee: { ok: true, feeSource: "custom", maxFeePerGas: "9000000000",
                                                             maxPriorityFeePerGas: "1" } })
                                 return probe.inFee("tierNormalEstimate").text })(), "< 0.01 gwei")
            check("anything but wei reads as nothing", v.gweiCeiling("1.5"), "")
            fake.feeTiersJson = JSON.stringify({ source: "eip1559", baseFeePerGas: "1000000000",
                tiers: { slow: { maxFeePerGas: "1200000000" }, normal: { maxFeePerGas: "1700000000" },
                         fast: { maxFeePerGas: "2500000000" } } })
            probe.publishQuote({})
            var asked = probe.quoted.length
            probe.inFee("tierFast").clicked()
            check("a click picks the tier", page.tier, "fast")
            check("...and re-quotes with it", probe.quoted.length > asked && JSON.parse(probe.quoted[probe.quoted.length - 1]).tier === "fast", true)
            check("...and the summary line follows", probe.node("feeSummary").text, "Fee: Fast ≤ 2.5 gwei")
            check("the sheet's one action is Done, primary", feeSheet.rightActions.length + " " + feeSheet.rightActions[0].text + " "
                  + feeSheet.rightActions[0].variant + " " + probe.primaries(feeSheet.contentItem), "1 Done 0 0")

            console.log("")
            console.log("Custom: the quote's figures, labelled with their units, to edit")
            probe.publishQuote({})
            probe.inFee("tierCustom").clicked()
            check("Custom on, the tiers off", probe.inFee("tierCustom").checked + "/" + probe.inFee("tierFast").checked, "true/false")
            check("its fields show", probe.inFee("maxFeeField").visible, true)
            check("max fee and priority fee prefilled in gwei", probe.inFee("maxFeeField").text + " / "
                  + probe.inFee("maxPriorityFeeField").text, "1.7 / 0.1694")
            check("...each labelled, with its unit", probe.inFee("maxFeeFieldLabel").text + " " + probe.inFee("maxFeeFieldUnit").text
                  + ", " + probe.inFee("maxPriorityFeeFieldLabel").text + " " + probe.inFee("maxPriorityFeeFieldUnit").text,
                  "Max fee gwei, Priority fee gwei")
            check("each call's gas limit prefilled", probe.inFee("gasLimitField_0").text + " / " + probe.inFee("gasLimitField_1").text,
                  "46000 / 180000")
            check("...named for its call, in gas", probe.inFee("gasLimitField_1Label").text + " / " + probe.inFee("gasLimitField_1Unit").text,
                  "Swap USDC for ETH on Uniswap V3: gas limit / gas")
            check("the nonce labelled; two transactions cannot be pinned to one, so it stays empty",
                  probe.inFee("nonceFieldLabel").text + " " + probe.inFee("nonceField").readOnly + " [" + probe.inFee("nonceField").text + "]",
                  "Nonce true []")
            var pre = JSON.parse(probe.quoted[probe.quoted.length - 1])
            check("the request carries the fees in wei; the prefilled gas limits aren't sent, so they stay estimated",
                  pre.maxFeePerGas + " / " + pre.maxPriorityFeePerGas + " / " + JSON.stringify(pre.gasLimits),
                  "1700000000 / 169400000 / undefined")
            check("the line reads Custom", probe.node("feeSummary").text, "Fee: Custom ≤ 1.7 gwei")
            probe.inFee("tierFast").clicked()
            check("a tier chosen again clears them", probe.inFee("tierCustom").checked + " [" + probe.inFee("maxFeeField").text + "]["
                  + probe.inFee("gasLimitField_1").text + "]", "false [][]")
            var cleared = JSON.parse(probe.quoted[probe.quoted.length - 1])
            check("...and the request is the tier's again", cleared.tier + " " + cleared.maxFeePerGas + " " + cleared.gasLimits, "fast undefined undefined")
            check("...as is the line, on the tier's quote", probe.node("feeSummary").text, "Fee: Fast ≤ 1.7 gwei")

            console.log("")
            console.log("editing a field selects Custom")
            probe.publishQuote({})
            probe.typeInto(probe.inFee("gasLimitField_1"), "250000")
            check("a gas limit typed turns Custom on", probe.inFee("tierCustom").checked + "/" + probe.inFee("tierFast").checked, "true/false")
            probe.typeInto(probe.inFee("maxPriorityFeeField"), "2")
            var custom = JSON.parse(probe.quoted[probe.quoted.length - 1])
            check("the swap's own limit goes out, the approval's left estimated", JSON.stringify(custom.gasLimits),
                  JSON.stringify([null, "250000"]))
            check("the tip as typed in gwei, with the max fee the quote suggested", custom.maxPriorityFeePerGas + " / " + custom.maxFeePerGas,
                  "2000000000 / 1700000000")
            check("and no nonce", custom.nonce, undefined)
            check("a fee set by hand reads Custom on the line", probe.node("feeSummary").text, "Fee: Custom ≤ 1.7 gwei")
            probe.typeInto(probe.inFee("maxFeeField"), "1.2.3")
            check("a fee that is not gwei is said in the sheet", probe.inFee("advancedError").text, "Max fee must be a number of gwei")
            probe.typeInto(probe.inFee("maxFeeField"), "")
            probe.inFee("gasLimitField_1").text = "12x"
            check("a field the sender would refuse is said in the sheet", probe.inFee("advancedError").text, "Gas limit 2 must be a whole number")
            probe.publishQuote({})
            check("...the button held", probe.node("swapButton").enabled, false)
            check("...and the reason says where to look, not the error itself", probe.node("swapReason").text, "Fix the fee you set")
            check("...which is not on the page's error line", probe.node("swapErrorLabel").visible, false)
            probe.inFee("tierNormal").clicked()
            check("a tier lets the bad field go too", probe.inFee("advancedError").visible + " [" + probe.inFee("gasLimitField_1").text + "]", "false []")
            feeSheet.rightActions[0].clicked()
            check("Done closes the sheet", feeSheet.visible, false)
            check("...and the line is back on the tier", probe.node("feeSummary").text, "Fee: Market ≤ 1.7 gwei")
            probe.publishQuote({})

            console.log("")
            console.log("Custom picked while the quote is still to come: the quote fills the gas limits")
            var ov = probe.inFee("feeOverrides")
            feeSheet.open()
            fake.quoteJson = "{}"
            ov.seen = ({})
            probe.inFee("tierCustom").clicked()
            check("no quote yet: the gas limits empty, Done held, the sheet says why",
                  "[" + probe.inFee("gasLimitField_0").text + "][" + probe.inFee("gasLimitField_1").text + "] "
                  + feeSheet.rightActions[0].enabled + " " + probe.inFee("customNeedsQuoteNote").visible, "[][] false true")
            probe.publishQuote({})
            check("the quote lands: each call's gas limit filled in", probe.inFee("gasLimitField_0").text + " / "
                  + probe.inFee("gasLimitField_1").text, "46000 / 180000")
            check("...and the priority fee Market's figures left out", probe.inFee("maxFeeField").text + " / "
                  + probe.inFee("maxPriorityFeeField").text, "1.7 / 0.1694")
            check("...a send of two needs no nonce, so Done is free", probe.inFee("nonceField").readOnly + " "
                  + feeSheet.rightActions[0].enabled + " " + probe.inFee("customIncompleteNote").visible, "true true false")
            probe.inFee("tierNormal").clicked()
            feeSheet.rightActions[0].clicked()
            check("...and a tier leaves it, Done closing", feeSheet.visible + " " + probe.inFee("tierCustom").checked, "false false")
            probe.publishQuote({})

            console.log("")
            console.log("Custom on a single-call swap: the nonce stays optional, the gas limit follows the quote until typed")
            var oneFee = function (gas) {
                return { ok: true, feeCeilingWeiDisplay: "0.0004", nativeSymbol: "ETH", feeSource: "eip1559", nonce: 7,
                         maxFeePerGas: "1700000000", maxPriorityFeePerGas: "169400000", gasLimit: gas,
                         legs: [{ gasLimit: gas, label: "Swap USDC for ETH on Uniswap V3" }] }
            }
            var one = function (gas) {
                return { needsApproval: false, approval: "none", fee: oneFee(gas),
                         calls: [{ kind: "swap", to: probe.router, label: "Swap USDC for ETH on Uniswap V3" }] }
            }
            probe.publishQuote(one(180000))
            feeSheet.open()
            probe.inFee("tierCustom").clicked()
            check("Custom: the gas limit prefilled, the nonce left empty",
                  probe.inFee("gasLimitField").text + " [" + probe.inFee("nonceField").text + "]", "180000 []")
            check("...its placeholder names the next one", probe.inFee("nonceField").placeholderText, "optional, next is 7")
            check("...Done is free without it", feeSheet.rightActions[0].enabled, true)
            check("...and the request pins no nonce", JSON.parse(probe.quoted[probe.quoted.length - 1]).nonce, undefined)
            check("...a prefilled limit isn't sent: the backend estimates it", JSON.stringify(JSON.parse(probe.quoted[probe.quoted.length - 1]).gasLimits), undefined)
            probe.publishQuote(one(260000))
            check("a new quote (another amount or route): the gas limit follows it", probe.inFee("gasLimitField").text, "260000")
            probe.typeInto(probe.inFee("gasLimitField"), "200000")
            check("a typed limit goes out as typed", JSON.stringify(JSON.parse(probe.quoted[probe.quoted.length - 1]).gasLimits), JSON.stringify(["200000"]))
            probe.publishQuote(one(300000))
            check("a limit typed by hand stays through the next quote (which echoes it)", probe.inFee("gasLimitField").text, "200000")
            check("...and below the last estimate made before it was typed, it warns, without holding Done",
                  probe.inFee("gasBelowEstimateNote").visible + " " + feeSheet.rightActions[0].enabled + " "
                  + (probe.inFee("gasBelowEstimateNote").text.indexOf("estimate 260000") >= 0), "true true true")
            probe.typeInto(probe.inFee("nonceField"), "7")
            check("a nonce typed by hand is pinned", JSON.parse(probe.quoted[probe.quoted.length - 1]).nonce, 7)
            fake.lastSwapOutcomeJson = JSON.stringify({ status: "broadcast", hashes: ["0xabc"] })
            check("a sent swap clears it, so the next swap takes the next nonce",
                  "[" + probe.inFee("nonceField").text + "] " + probe.inFee("tierCustom").checked, "[] true")
            fake.lastSwapOutcomeJson = ""
            var outDlg = probe.find(v, "swapOutcomeDialog")
            if (outDlg && outDlg.visible) outDlg.close()
            probe.inFee("tierNormal").clicked()
            feeSheet.rightActions[0].clicked()
            probe.publishQuote({})

            console.log("")
            console.log("the slippage pencil opens the Max slippage sheet, on the Settings tab's values")
            var slipSheet = probe.find(v, "slippageSheet")
            probe.node("slippageEditButton").clicked()
            check("the pencil opens it", slipSheet.visible, true)
            check("...titled Max slippage", slipSheet.title, "Max slippage")
            check("...not the Fee sheet", feeSheet.visible, false)
            check("Auto is on, as in Settings", probe.inSlippage("sheetSlippageAuto").checked, true)
            check("...with the deadline", probe.inSlippage("sheetDeadlineField").text, "30")
            var sf = probe.inSlippage("sheetSlippageField")
            check("Custom off, its field empty", probe.inSlippage("sheetSlippageCustom").checked + " [" + sf.text + "]", "false []")
            probe.inSlippage("sheetSlippageCustom").clicked()
            check("Custom picks with the field empty", probe.inSlippage("sheetSlippageCustom").checked + "/"
                  + probe.inSlippage("sheetSlippageAuto").checked, "true/false")
            check("...prefilled with the current figure, selected to type over", sf.text + " [" + sf.textInput.selectedText + "]", "0.5 [0.5]")
            check("...the setting still Auto until it is applied", probe.node("slippageSummary").text, "Max slippage: Auto 0.5%")
            probe.inSlippage("sheetSlippageAuto").clicked()
            check("Auto again takes the unapplied figure away", probe.inSlippage("sheetSlippageCustom").checked + " [" + sf.text + "]", "false []")
            asked = probe.quoted.length
            probe.typeInto(sf, "1")
            check("typing a figure selects Custom", probe.inSlippage("sheetSlippageCustom").checked, true)
            probe.typeInto(probe.inSlippage("sheetDeadlineField"), "20")
            slipSheet.rightActions[0].clicked()
            check("Done closes it", slipSheet.visible, false)
            check("closing applies the fields: the line reads the custom figure", probe.node("slippageSummary").text, "Max slippage: Custom 1%")
            check("...the quote's row too", probe.node("slippageRow").value, "1%")
            var rq = JSON.parse(probe.quoted[probe.quoted.length - 1])
            check("...and it re-quoted with both", (probe.quoted.length > asked) + " " + rq.slippageBps + " " + rq.deadlineMins, "true 100 20")
            check("the Settings tab reads the same values", probe.node("slippageField").text + "/" + probe.node("deadlineField").text, "1/20")
            probe.node("slippageAuto").clicked()
            check("and a change in Settings shows on the line", probe.node("slippageSummary").text, "Max slippage: Auto 0.5%")
            check("...and in the sheet", probe.inSlippage("sheetSlippageAuto").checked, true)
            probe.typeInto(probe.node("deadlineField"), "30")
            probe.node("deadlineField").apply()
            check("...the deadline too", probe.inSlippage("sheetDeadlineField").text, "30")

            console.log("")
            console.log("Custom left empty goes back to Auto, in the sheet and in Settings alike")
            probe.node("slippageEditButton").clicked()
            probe.typeInto(sf, "1")
            slipSheet.rightActions[0].clicked()
            check("a custom 1% set", probe.node("slippageSummary").text, "Max slippage: Custom 1%")
            probe.node("slippageEditButton").clicked()
            check("no hint while the field holds a figure", probe.inSlippage("sheetSlippageEmptyHint").visible, false)
            probe.typeInto(sf, "")
            check("cleared, Custom stays chosen", probe.inSlippage("sheetSlippageCustom").checked, true)
            check("...and a hint says what Done will do", probe.inSlippage("sheetSlippageEmptyHint").visible + " "
                  + probe.inSlippage("sheetSlippageEmptyHint").text, "true Left empty, max slippage goes back to Auto (0.5%).")
            slipSheet.rightActions[0].clicked()
            check("Done reverts to Auto", probe.node("slippageSummary").text + " / " + probe.node("slippageAuto").checked, "Max slippage: Auto 0.5% / true")
            probe.node("slippageEditButton").clicked()
            probe.inSlippage("sheetSlippageCustom").clicked()
            probe.typeInto(sf, "")
            slipSheet.rightActions[0].clicked()
            check("Custom chosen and emptied under Auto stays Auto", probe.node("slippageSummary").text + " / "
                  + probe.inSlippage("sheetSlippageAuto").checked, "Max slippage: Auto 0.5% / true")
            var setf = probe.node("slippageField")
            probe.node("slippageCustom").clicked()
            check("Settings: Custom prefills the figure, selected", probe.node("slippageCustom").checked + " " + setf.text + " ["
                  + setf.textInput.selectedText + "]", "true 0.5 [0.5]")
            probe.typeInto(setf, "")
            v.selectTab(2)
            check("...emptied, the same hint", probe.node("slippageEmptyHint").visible, true)
            v.selectTab(0)
            setf.apply()
            check("...and leaving it goes back to Auto", probe.node("slippageAuto").checked + " " + probe.node("slippageSummary").text,
                  "true Max slippage: Auto 0.5%")
            probe.typeInto(setf, "2")
            check("...typing a figure there selects Custom too", probe.node("slippageCustom").checked, true)
            setf.apply()
            check("...and applies it", probe.node("slippageSummary").text, "Max slippage: Custom 2%")
            probe.node("slippageAuto").clicked()
            probe.publishQuote({})
            check("one primary button on the page: the action", probe.primaries(page), 1)

            console.log("")
            console.log("the action bar is pinned under the form, which scrolls above it")
            var bar = probe.node("swapActionBar"), scroll = probe.node("swapScroll")
            check("the form lives in the scroll view, not beside the bar",
                  probe.node("swapForm").parent === scroll.contentItem.contentItem
                  || probe.node("swapForm").parent.parent === scroll.contentItem, true)
            check("with the quote and the fee line, the bar ends at the page's foot", Math.round(bar.mapToItem(page, 0, bar.height).y), Math.round(page.height))
            check("...with Review swap inside the page", probe.node("swapButton").mapToItem(page, 0, probe.node("swapButton").height).y <= page.height, true)
            check("...and the reason in the bar beside it", probe.within(probe.node("swapReason"), bar), true)
            check("the form scrolls in the space above the bar", Math.round(scroll.height + bar.height), Math.round(page.height))

            console.log("")
            console.log("the figures are withdrawn the moment the form changes")
            sellField.text = "1001"
            check("a changed amount unpairs the quote", probe.node("buyAmountField").text, "")
            check("...and the button no longer offers it", probe.node("swapButton").enabled, false)
            sellField.text = "1000"
            check("the same request pairs again", probe.node("buyAmountField").text, "0.33327")

            console.log("")
            console.log("what the quote can say against the swap")
            probe.publishQuote({ insufficientBalance: true })
            check("a balance short of the amount", probe.node("swapReason").text, "Insufficient USDC balance")
            probe.publishQuote({ fee: { ok: false, error: "the account cannot afford this: 0.001 ETH short" } })
            check("a fee the account cannot pay", probe.node("swapReason").text, "Not enough ETH for gas")
            check("...with the sender's words in the Fee sheet", probe.inFee("feeErrorLabel").text, "Fee: the account cannot afford this: 0.001 ETH short")
            probe.publishQuote({ priceImpactBps: 350 })
            check("3.5% impact is a warning colour, not a gate", probe.node("swapReason").text, "")
            probe.publishQuote({ priceImpactBps: 800 })
            check("8% impact needs an acknowledgement", probe.node("swapReason").text, "Tick “I understand the price impact” first")
            check("...and the button waits for it", probe.node("swapButton").enabled, false)
            check("...beside a warning that says the figure", probe.node("impactWarning").visible, true)
            page.impactAcknowledged = true
            check("acknowledged, the swap is offered", probe.node("swapButton").enabled, true)
            sellField.text = "999"
            check("...and a changed form asks again", page.impactAcknowledged, false)
            sellField.text = "1000"
            fake.quoteJson = "{}"; fake.quoteRequestJson = ""
            fake.swapError = "no route found"
            check("no route, in the module's words", probe.node("swapReason").text, "No route")
            check("...and the reason is on screen", probe.node("swapErrorLabel").text, "no route found")
            fake.swapError = "no answer within 8699ms: operation timed out"
            check("any other refusal says the quote failed, not that a swap is on offer", probe.node("swapReason").text, "Could not quote")
            fake.swapError = ""
            probe.publishQuote({ fee: { ok: false, error: "the node did not answer" } })
            check("a fee that could not be priced for another reason says so", probe.node("swapReason").text, "Fee unavailable")
            probe.publishQuote({})
            fake.pendingRequestId = "snd_9"
            check("a swap awaiting a human holds the button", probe.node("swapReason").text, "Waiting for approval")
            check("...which still reads Review swap", probe.node("swapButton").text, "Review swap")
            fake.pendingRequestId = ""

            console.log("")
            console.log("Swap max, as the Bitcoin wallet's Send max: a switch on its own line")
            var maxSwitch = probe.node("sellMaxSwitch")
            sellField.text = "100"
            check("a token: everything it holds", maxSwitch.text, "Swap max: 2500 USDC")
            check("...on its own line, a switch, off", maxSwitch.visible + "/" + maxSwitch.checked, "true/false")
            maxSwitch.clicked()
            check("on, it fills the amount", sellField.text, "2500")
            check("...and the request carries it", JSON.parse(probe.quoted[probe.quoted.length - 1]).amountUnits, "2500")
            check("...the field still editable", sellField.readOnly, false)
            sellField.text = "2400"
            check("another amount turns it off", page.swapMax + "/" + maxSwitch.checked, "false/false")
            maxSwitch.clicked()
            maxSwitch.clicked()
            check("off again, the amount typed before comes back", sellField.text, "2400")
            page.selectToken("buy", probe.usdcToken)
            check("ether: the sides swapped, and Swap max starts off", page.sellSymbol + "/" + page.swapMax, "ETH/false")
            check("ether keeps the chosen tier's max fee for a swap's gas back: 1.5 less 1.7 gwei × 300000",
                  maxSwitch.text, "Swap max: 1.49949 ETH")
            maxSwitch.clicked()
            check("on, the field holds the exact rest", sellField.text, "1.49949")
            check("...and says what it keeps back", probe.node("sellMaxNote").text, "Keeps 0.00051 ETH back for the network fee.")
            probe.publishQuote({ fee: { ok: true, feeCeilingWei: "600000000000000", feeCeilingWeiDisplay: "0.0006",
                                        maxFeePerGas: "1700000000", maxPriorityFeePerGas: "1", feeSource: "feeHistory" } })
            check("a quote's own fee ceiling, once named, is what is kept back", sellField.text, "1.4994")
            check("...still on", page.swapMax, true)
            probe.publishQuote({ fee: { ok: true, feeCeilingWei: "100000000000000", feeCeilingWeiDisplay: "0.0001",
                                        maxFeePerGas: "1700000000", maxPriorityFeePerGas: "1", feeSource: "feeHistory" } })
            check("...and a lower one later does not move the field back up", sellField.text, "1.4994")
            sellField.text = "1"
            check("editing turns it off", page.swapMax, false)
            fake.balancesJson = JSON.stringify([{ symbol: "ETH", native: true, display: "0.0001", exact: "0.0001" },
                                                { symbol: "USDC", address: probe.usdc, display: "2500", exact: "2500" }])
            check("less ether than the fee: Swap max is offered but cannot go on", maxSwitch.enabled, false)
            check("...and says why", probe.node("sellMaxNote").text, "Not enough ETH to pay the network fee.")
            fake.balancesJson = JSON.stringify([{ symbol: "ETH", native: true, display: "1.5", exact: "1.5" },
                                                { symbol: "USDC", address: probe.usdc, display: "2500", exact: "2500" }])
            check("the base-unit sums are exact", v.subBase("1500000000000000000", "600000000000000") + " "
                  + v.fromBase("1499400000000000000", 18) + " " + v.mulBase("1700000000", 300000) + " "
                  + v.toBase("1.5", 18) + " " + v.subBase("1", "2"), "1499400000000000000 1.4994 510000000000000 1500000000000000000 ")
            page.selectToken("buy", probe.ethToken)
            sellField.text = "1000"
            probe.publishQuote({})
            check("back to 1000 USDC for ETH", page.sellSymbol + "/" + page.buySymbol + " " + probe.node("swapButton").enabled, "USDC/ETH true")

            console.log("")
            console.log("the review dialog lists every transaction the signer will be asked for")
            var review = probe.find(v, "reviewDialog")
            check("you pay", probe.inDialog("reviewDialog", "reviewPay").value, "1000 USDC")
            check("you receive", probe.inDialog("reviewDialog", "reviewReceive").value, "0.33327 ETH")
            check("at least", probe.inDialog("reviewDialog", "reviewMin").value, "0.33161 ETH")
            check("the first transaction is the approval", probe.inDialog("reviewDialog", "reviewCall_0").text, "1. Approve USDC for Uniswap · 0x1c7D…7238")
            check("the second is the swap", probe.inDialog("reviewDialog", "reviewCall_1").text, "2. Swap USDC for ETH on Uniswap V3 · 0x3bFA…e48E")

            console.log("")
            console.log("an error stays where its action was taken")
            review.open()
            review.confirmed()
            check("Confirm waits on the backend", v.swapSubmitting, true)
            fake.swapError = "Rejected: the pool moved"
            check("the review says why, without the machine code", probe.inDialog("reviewDialog", "reviewError").text, "the pool moved")
            check("...and frees its Confirm", v.swapSubmitting, false)
            check("the page does not repeat it under the open review", probe.node("swapErrorLabel").visible, false)
            review.close()
            check("closed, the review forgets it", review.error, "")
            check("...and the page does not take it over", probe.node("swapErrorLabel").visible, false)
            fake.swapError = ""
            fake.swapError = "no route found"
            check("a quote's own refusal is the page's", probe.node("swapErrorLabel").text, "no route found")
            networkSheetOpen()
            check("...held back while a sheet is up", probe.node("swapErrorLabel").visible, false)
            probe.find(v, "networkSheet").close()
            fake.swapError = ""
            fake.lastError = "ReadFailed: the node did not answer"
            check("a failed read shows under the header, code stripped", probe.node("errorLabel").text, "the node did not answer")
            networkSheetOpen()
            check("...and not while a sheet is up", probe.node("errorRow").visible, false)
            probe.find(v, "networkSheet").close()
            check("...back once it closes", probe.node("errorRow").visible, true)
            fake.lastError = ""
            review.open()
            review.confirmed()
            v.submitTimedOut()
            check("a Confirm nobody answers does not hold the button", v.swapSubmitting, false)
            check("...and the review says the swap may have been made, not that nothing was sent",
                  probe.inDialog("reviewDialog", "reviewError").text,
                  "No answer came about this swap, so it may have been made. Check Activity and the Signer app before trying again.")
            review.close()

            console.log("")
            console.log("while a swap is handed over, the backend decides how its review ends")
            review.open()
            review.confirmed()
            review.cancelled()
            check("Back does nothing between the click and the backend's answer", review.visible, true)
            check("...nor do Escape, a press outside or a drag down", review.closePolicy, 0)  // Popup.NoAutoClose
            v.swapSubmitting = false
            fake.swapSubmitting = true
            review.cancelled()
            check("...nor while the backend says it is submitting", review.visible, true)
            check("...and Confirm stays off", probe.inDialog("reviewDialog", "reviewConfirm").enabled, false)
            fake.swapSubmitUnknown = true
            fake.swapSubmitting = false
            check("an answer given up on is not known, with where to look", probe.inDialog("reviewDialog", "reviewError").text,
                  v.submitUnknownText)
            check("...and the review can be put away again", review.closePolicy !== 0, true)
            review.cancelled()
            check("...by Back", review.visible, false)
            check("the page keeps saying it", probe.node("swapErrorLabel").text, v.submitUnknownText)
            fake.swapSubmitUnknown = false
            check("...until the next submit", probe.node("swapErrorLabel").visible, false)

            console.log("")
            console.log("the Activity tab shows this app's bundles, one card per swap")
            v.selectTab(1)
            activitySettle.start()
        }
    }
    Timer {
        id: activitySettle
        interval: 300
        onTriggered: {
            var v = view.item
            check("no explanatory line over the cards", probe.node("activityNote").visible, "<missing>")
            check("...the page holds nothing about \"Swaps made from this app\"",
                  probe.textsContaining(probe.find(v, "activityPage"), "Swaps made from this app"), 0)
            check("one row for the two-transaction swap", probe.node("swapTitle_snd_1").text, "Swap 1000 USDC for 0.33327 ETH")
            check("...settled as a whole", probe.node("swapStatus_snd_1").text, "confirmed")
            check("...counting its transactions", String(probe.node("swapWhen_snd_1").text).indexOf("2 transactions") > 0, true)
            check("...and saying what it received, off the receipt",
                  String(probe.node("swapWhen_snd_1").text).indexOf("received 0.3331 ETH") > 0, true)
            check("an unmeasured swap claims nothing received", v.receivedLine({ swap: { symbolOut: "ETH" } }), "")
            check("the swap is a framed card", probe.node("swapRow_snd_1").contentItem !== undefined
                  && probe.node("swapRow_snd_1").background !== null, true)
            probe.node("swapDetails_snd_1").clicked()
            var nav = probe.find(v, "nav")
            check("its Details opens the swap's own screen", nav.depth, 2)
            var screen = nav.currentItem
            check("...titled the same", probe.find(screen, "swapDetailTitle").text, "Swap 1000 USDC for 0.33327 ETH")
            check("...with the minimum it was sent with", probe.find(screen, "swapDetailMin").value, "0.33161 ETH")
            check("...and what actually arrived", probe.find(screen, "swapDetailReceived").value, "0.3331 ETH")
            check("...shown, because the receipt said so", probe.find(screen, "swapDetailReceived").visible, true)
            check("...copying every digit", probe.find(screen, "swapDetailReceived").copyValue, "0.3331")
            check("...who asked, then the backend the sender attested", probe.find(screen, "swapDetailOrigin").value,
                  "uniswap_ui, through uniswap_backend")
            check("...and a row from before the backend names its origin alone", v.askedBy({ origin: "host" }), "host")
            check("...or nothing at all", v.askedBy({}), "—")
            check("...and both legs", probe.find(screen, "swapLegLabel_1").text, "2. Swap USDC for ETH on Uniswap V3")
            check("...each with its hash to copy", probe.find(screen, "swapLegHash_0").copyValue, "0xa0")

            console.log("")
            console.log("a swap no receipt log measured (ether out before Glamsterdam) says nothing")
            var unmeasured = JSON.parse(fake.swapsJson)
            delete unmeasured[0].received
            delete unmeasured[0].receivedDisplay
            delete unmeasured[0].receivedExact
            fake.swapsJson = JSON.stringify(unmeasured)
            check("no Received row: quoted is not received", probe.find(screen, "swapDetailReceived").visible, false)
            check("...and its row claims nothing", String(probe.node("swapWhen_snd_1").text).indexOf("received"), -1)

            console.log("")
            console.log("an empty and an unknown list are two different answers")
            v.back()
            fake.swapsJson = "[]"
            check("no swaps: said in words", probe.node("swapsEmpty").visible, true)
            fake.swapsJson = ""
            check("not read: an em-dash, never 'no swaps'", probe.node("swapsUnknownNote").text, "—")
            check("...and the empty line is down", probe.node("swapsEmpty").visible, false)

            console.log("")
            console.log("RESULT: " + (probe.failures ? probe.failures + " FAILED" : "ALL PASS"))
            Qt.exit(probe.failures ? 1 : 0)
        }
    }
}
