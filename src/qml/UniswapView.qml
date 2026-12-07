import QtQuick 2.15
import QtQuick.Controls 2.15
import QtQuick.Layouts 1.15
import Logos.Controls
import Logos.Layouts
import Logos.Icons
import Logos.Theme
import "kit" as Kit
import "kit/fees.js" as Fees
import "accountkit" as Accounts
import "accountkit/roster.js" as Roster
import "errors.js" as Errors

// The Uniswap app. One question per screen, as the wallet: sell one token, buy another,
// everything else under the two cards, and this app's network visible at all times. The
// network is chosen here from eth_rpc_module's enabled, in-scope chains.
//
// It holds no secret and sends nothing: uniswap_module quotes and builds, tx_sender_module
// sends, evm_signer_ui takes the human's yes — once, for every call of the swap. Every
// item showing a string this view did not author sets `textFormat: Text.PlainText`.
Item {
    id: root
    objectName: "uniswapRoot"
    anchors.fill: parent

    Rectangle { anchors.fill: parent; color: Theme.palette.background }

    readonly property var backend: logos.module("uniswap_ui")

    // Fed by the signal AND seeded: a view built after ui-host handed over never sees one.
    property bool ready: false
    Component.onCompleted: root.ready = root.backend !== null
                                        && logos.isViewModuleReady("uniswap_ui")
    Connections {
        target: logos
        function onViewModuleReadyChanged(moduleName, isReady) {
            if (moduleName === "uniswap_ui") root.ready = isReady && root.backend !== null
        }
    }

    property string lastCopiedValue: ""
    // From the click until the backend has either taken the swap or refused it. Both clear
    // it, or a refusal leaves the button dead with nothing on the page to revive it.
    property bool swapSubmitting: false
    // Busy from the click (the backend's word reaches the view late) until the backend says
    // the submit is over.
    readonly property bool submitting: swapSubmitting || (ready && backend.swapSubmitting === true)
    // The backend got no answer about the swap, so it may have been made. Never "failed".
    readonly property string submitUnknownText:
        "No answer came about this swap, so it may have been made. Check Activity and the Signer app before trying again."
    // ── one error, one place ─────────────────────────────────────────────────────
    // swapError stays set until the next success. The review keeps its own refusal, read as its
    // Confirm is answered, and shows it itself; the page's line shows only what the page did:
    // never while a sheet is up, and never an error already on screen when one opened or closed.
    readonly property bool sheetUp: reviewDialog.visible || networkSheet.visible || tokenPicker.visible
                                    || feeSheet.visible || slippageSheet.visible
    property string swapErrorSeen: ""
    onSheetUpChanged: root.swapErrorSeen = root.ready ? root.backend.swapError : ""
    // A submit that got no answer stays said on the page until the next one, the review closed.
    readonly property string swapPageError:
        !ready || sheetUp ? ""
        : root.backend.swapSubmitUnknown === true && !root.swapPending ? root.submitUnknownText
        : root.backend.swapError === swapErrorSeen ? "" : Errors.human(root.backend.swapError)
    // The wallet-wide read failure, under the header; held back while a sheet is up.
    readonly property string pageError: !ready || sheetUp ? "" : Errors.human(root.backend.lastError)

    // A submit nobody answered: the backend gives up on its own call and says so
    // (swapSubmitUnknown), but a click whose call never reached it hears nothing at all, so
    // the button must not wait forever on it. Whether a swap was made is not known either way.
    Timer {
        id: submitWatchdog
        interval: 95000
        running: root.swapSubmitting
        onTriggered: root.submitTimedOut()
    }
    function submitTimedOut() {
        if (!root.swapSubmitting) return
        root.swapSubmitting = false
        reviewDialog.shownError = root.submitUnknownText
    }

    property string approvalNote: ""
    property string intentNote: ""
    property string dismissedOutcome: ""

    readonly property var swapOutcome: root.ready ? j(backend.lastSwapOutcomeJson, "{}") : ({})
    // A pinned nonce is spent by the swap that carried it: the next swap must not reuse it.
    onSwapOutcomeChanged: if (swapOutcome.status === "broadcast") advanced.clearNonce()
    readonly property var outcomeHashes: root.swapOutcome.hashes !== undefined
                                         ? root.swapOutcome.hashes : []
    function dismissOutcome() { root.dismissedOutcome = root.backend.lastSwapOutcomeJson }
    readonly property bool showOutcome: root.ready && !root.swapPending
        && backend.lastSwapOutcomeJson !== ""
        && backend.lastSwapOutcomeJson !== root.dismissedOutcome

    // Ask whoever provides a capability to take over, through the backend and intents_module.
    // The provider declares these hand-offs, so the user stays there and the answer only ever
    // matters to say that nobody went.
    property var handoffUnavailable: ({})
    function askFor(intent, whenUnavailable) {
        root.intentNote = ""
        var words = root.handoffUnavailable; words[intent] = whenUnavailable; root.handoffUnavailable = words
        if (intent === "evm.accounts.manage") root.backend.askManageAccounts()
        else if (intent === "evm.token_lists.configure") root.backend.askConfigureTokenLists()
    }
    readonly property var handoff: ready ? j(backend.handoffJson, "{}") : ({})
    onHandoffChanged: {
        var h = root.handoff
        if (h.state === "asking") root.intentNote = ""
        if (h.state !== "error" || h.error === "cancelled") return
        root.intentNote = h.error === "unavailable"
            ? (root.handoffUnavailable[h.intent] || "No app on this device can do that.")
            : "That request did not go through (" + h.error + ")."
    }

    // The wallets still locked: their accounts show once the person unlocks them.
    readonly property var signerWallets: {
        if (!ready) return []
        try { return JSON.parse(backend.signerWalletsJson) } catch (e) { return [] }
    }
    // Why an Unlock went nowhere, under the notices; a later Unlock clears it.
    property string unlockNote: ""
    function unlockWallets(seeds) {
        root.unlockNote = ""
        root.backend.askUnlockWallets(JSON.stringify({ seeds: seeds }))
    }
    // The backend reads again once they are unlocked, or when it isn't known: a timeout or a
    // failure may cover an unlock the Signer made all the same.
    readonly property var unlockAsk: ready ? j(backend.unlockJson, "{}") : ({})
    onUnlockAskChanged: {
        var u = root.unlockAsk
        if (u.state === "asking") root.unlockNote = ""
        if (u.state !== "error" || u.error === "cancelled") return
        root.unlockNote = u.error === "unavailable"
            ? "No app on this device unlocks wallets."
            : u.error === "timeout" || u.error === "failed"
            ? "It isn't known whether the wallet was unlocked. Check the Signer app before trying again."
            : "The wallet was not unlocked. Try again."
    }

    // The backend points a signer at the swap waiting on a human as its handle arrives, and
    // withdraws the swap when no signer will show it. The answer is ADVISORY: the sender's
    // status is what settles the swap. An answer about a swap that is no longer the pending
    // one says nothing here. Basecamp brings the Signer up only for an ask soon after a click
    // here, and the ask follows the swap's build, so the words always say where to approve.
    readonly property var approvalAsk: ready ? j(backend.approvalAskJson, "{}") : ({})
    onApprovalAskChanged: {
        var a = root.approvalAsk
        if (!root.ready || a.handle === undefined || a.handle !== root.backend.pendingApprovalHandle) return
        if (a.state === "asking") root.approvalNote = ""
        if (a.state !== "error" || a.error === "cancelled") return
        // Still approvable in the Signer: not reached by intent, or shown and not answered.
        root.approvalNote = a.error === "unavailable" || a.error === "timeout" || a.error === "failed"
            ? "Approve this swap in the Signer app to send it."
            : "Could not reach a signer (" + a.error + ")."
    }

    Connections {
        target: root.ready ? root.backend : null
        function onPendingRequestIdChanged() {
            if (root.swapPending) {
                root.swapSubmitting = false
                reviewDialog.close()
            }
        }
        function onSwapSubmittingChanged() {
            if (!root.backend.swapSubmitting) root.swapSubmitting = false
        }
        function onSwapSubmitUnknownChanged() {
            if (root.backend.swapSubmitUnknown) {
                root.swapSubmitting = false
                reviewDialog.shownError = root.submitUnknownText
            }
        }
        function onSwapErrorChanged() {
            if (root.backend.swapError.length > 0) {
                // A refusal of the review's own Confirm: the review says why, as it was given.
                if (root.swapSubmitting) reviewDialog.shownError = Errors.human(root.backend.swapError)
                root.swapSubmitting = false
            } else {
                root.swapErrorSeen = ""
            }
        }
        function onPendingApprovalHandleChanged() {
            if (root.backend.pendingApprovalHandle !== "") root.approvalNote = ""
        }
        function onLastSwapOutcomeJsonChanged() {
            if (root.backend.lastSwapOutcomeJson === "") root.dismissedOutcome = ""
        }
    }

    onSelectedChanged: if (accountPicker) accountPicker.syncIndex()

    function j(text, fallback) {
        try { return JSON.parse(text && text.length ? text : fallback) }
        catch (e) { return JSON.parse(fallback) }
    }

    readonly property var net: ready ? j(backend.activeNetworkJson, "{}") : ({})
    readonly property var networks: ready ? j(backend.networksJson, "[]") : []
    readonly property var accounts: ready ? j(backend.accountsJson, "[]") : []
    readonly property var accountLabels: ready ? j(backend.accountLabelsJson, "{}") : ({})
    readonly property var accountWallets: ready ? j(backend.accountWalletsJson, "{}") : ({})
    // The signer manager's roster: each account once, with its wallet and every signer holding it.
    readonly property var accountRoster: ready ? j(backend.accountRosterJson, "[]") : []
    // The picker's rows: this app's accounts, in its order, each as the roster has it.
    readonly property var accountEntries: accounts.map(function (a) { return root.accountEntry(a) })
    readonly property var selectedEntry: selected ? accountEntry(selected) : null
    readonly property var fees: ready ? j(backend.feeTiersJson, "{}") : ({})
    readonly property bool feeTiersLoading: ready && backend.feeTiersLoading
    readonly property bool feesPending: feeTiersLoading && root.fees.source === undefined
    // What a tier pays per gas at most, as a short ceiling: "≤ 1.7 gwei", "< 0.01 gwei", or ""
    // when nothing named one. The chosen tier's line is the live quote's own max fee, the figure
    // the Max fee row under it shows; fee_module's suggestion (read with the page's other data,
    // not with each quote) prices the other two. Read as fee_module sends them: `tiers.<tier>`
    // is `{ maxFeePerGas, maxPriorityFeePerGas }` in decimal wei. The cost of the swap itself at
    // each tier would need a quote per tier; the sender prices the chosen one only.
    function tierEstimate(t) {
        var live = swapForm.q.fee
        if (t === swapPage.tier && live && live.ok !== false && live.feeSource !== "custom"
            && Fees.isWhole(Fees.text(live.maxFeePerGas)))
            return root.gweiCeiling(live.maxFeePerGas)
        var x = root.fees.tiers !== undefined && root.fees.tiers !== null ? root.fees.tiers[t] : undefined
        if (x === undefined || x === null) return ""
        return root.gweiCeiling(typeof x === "object" ? x.maxFeePerGas : x)
    }
    // Wei per gas as a ceiling a person can read: three significant digits, never below the
    // figure by more than a tenth of a percent ("≤ 1 gwei" for 1.000000032), and anything under
    // a hundredth of a gwei as "< 0.01 gwei" (a testnet's base fee is a few wei). The exact
    // figure stays in the Max fee row and the review.
    function gweiCeiling(wei) {
        var s = Fees.text(wei)
        if (!Fees.isWhole(s)) return ""
        var n = Number(s)
        if (n === 0) return "0 gwei"
        if (n < 1e7) return "< 0.01 gwei"
        var g = n / 1e9
        var r = Number(g.toPrecision(3))
        if (r < g * 0.999) {
            var step = Math.pow(10, Math.floor(Math.log(g) / Math.LN10) - 2)
            r = Number((Math.ceil(g / step) * step).toPrecision(3))
        }
        return "≤ " + String(r) + " gwei"
    }
    readonly property var settings: ready ? j(backend.settingsJson, "{}") : ({})
    readonly property int slippageBps: settings.slippageBps !== undefined ? settings.slippageBps : 50
    readonly property int deadlineMins: settings.deadlineMins !== undefined ? settings.deadlineMins : 30

    readonly property var vp: ready ? j(backend.verifiedProxyJson, "{}") : ({})
    readonly property bool verificationOn: ready && vp.mode !== undefined && vp.mode !== "off"

    // ── scoped values: the ONLY place a scoped backend property is read ───────────
    readonly property bool scoped: ready && backend.scopedDataFresh
    readonly property bool dataLoading: ready && backend.dataLoading
    readonly property bool balancesKnown: scoped && backend.balancesJson.length > 0
    readonly property var balances: balancesKnown ? j(backend.balancesJson, "[]") : []
    readonly property string balancesRoute: balancesKnown ? backend.balancesRoute : ""
    readonly property bool tokensKnown: ready && backend.tokensJson.length > 0
    readonly property var tokens: tokensKnown ? j(backend.tokensJson, "[]") : []
    readonly property bool swapsKnown: scoped && backend.swapsJson.length > 0
    readonly property var swaps: swapsKnown ? j(backend.swapsJson, "[]") : []
    readonly property bool sweeping: swapsKnown && backend.sweepingReceipts
    readonly property var quote: scoped ? j(backend.quoteJson, "{}") : ({})
    readonly property string quoteRequest: scoped ? backend.quoteRequestJson : ""
    readonly property bool quoteStale: scoped && backend.quoteStale
    readonly property bool quoteLoading: ready && backend.quoteLoading

    // The catalogue, chain-scoped: the reply names the chain it answered for.
    readonly property bool catalogueKnown: ready && backend.catalogueJson.length > 0
    readonly property var catalogue: catalogueKnown ? j(backend.catalogueJson, "{}") : ({})
    readonly property bool catalogueForChain: catalogueKnown && catalogue.chainId === net.chainId
    readonly property var catalogueTokens: catalogueForChain && catalogue.tokens !== undefined
                                           ? catalogue.tokens : []
    readonly property bool catalogueLoading: ready && backend.catalogueLoading
    readonly property string catalogueError: catalogueForChain && catalogue.listError !== undefined
                                             ? String(catalogue.listError) : ""
    // More pages than are on screen: the answer's own word for it, and the next page loads as
    // the picker scrolls.
    readonly property bool catalogueHasMore: catalogueForChain && catalogue.hasMore === true
    readonly property int catalogueShown: catalogueForChain && typeof catalogue.shown === "number" ? catalogue.shown : -1
    readonly property int catalogueTotal: catalogueForChain && typeof catalogue.total === "number" ? catalogue.total : -1

    readonly property string netName: net.name !== undefined ? net.name : ""
    readonly property bool netKnown: netName.length > 0
    readonly property string nativeSymbol: net.nativeSymbol !== undefined ? net.nativeSymbol : ""
    readonly property bool isTestnet: net.testnet === true
    function networkLabel() { return netKnown ? netName + (isTestnet ? " (testnet)" : "") : "—" }
    function networkChoiceLabel(n) {
        var name = n.name !== undefined && String(n.name).length ? String(n.name) : "Chain " + n.chainId
        return name + " · " + n.chainId
    }
    readonly property bool swapPending: ready && backend.pendingRequestId.length > 0
    readonly property string selected: ready ? backend.selectedAccount : ""
    // The wallets still locked, and the two states without an account to swap from: nothing at
    // all yet, and everything locked.
    readonly property var lockedWallets: Roster.lockedWallets(root.signerWallets)
    readonly property bool noAccounts: ready && accounts.length === 0
    readonly property bool fullyLocked: noAccounts && lockedWallets.length > 0
    readonly property var mainnetChains: networks.filter(function (n) { return n.testnet !== true })
    readonly property var testnetChains: networks.filter(function (n) { return n.testnet === true })

    readonly property url iconArrowLeft: Qt.resolvedUrl("assets/arrow-left.svg")
    readonly property url iconTriangleDown: Qt.resolvedUrl("assets/triangle-down.svg")
    readonly property url iconRefresh: Qt.resolvedUrl("assets/refresh.svg")
    readonly property url iconArrowDown: Qt.resolvedUrl("assets/arrow-down.svg")
    // LogosIcons has no pencil yet: Remix pencil-line, bundled with the other app icons.
    readonly property url iconEdit: Qt.resolvedUrl("assets/edit.svg")

    // The Swap tab's one line on the fee and slippage. The fee reads the chosen tier and what
    // it pays per gas at most, or, while the Fee sheet's Custom is chosen, "Custom" with the max
    // fee it set.
    readonly property string feeSummaryText: {
        if (advanced.custom) {
            var o = advanced.overrides
            var c = o.maxFeePerGas !== undefined ? root.gweiCeiling(o.maxFeePerGas) : ""
            return "Fee: Custom" + (c.length ? " " + c : "")
        }
        var e = root.tierEstimate(swapPage.tier)
        return "Fee: " + Fees.tierName(swapPage.tier) + (e.length ? " " + e : "")
    }
    readonly property string slippageSummaryText:
        "Max slippage: " + (root.settings.autoSlippage === true ? "Auto " : "Custom ") + (root.slippageBps / 100) + "%"

    // A pencil beside a summary: a 32px ghost button in secondary grey, full text on hover.
    component EditIcon: LogosIconButton {
        property string tip: ""
        size: Theme.size.controlSmall
        iconSize: Theme.size.iconSmall
        flat: true
        iconSource: root.iconEdit
        iconColor: isActive ? Theme.palette.text : Theme.palette.textSecondary
        Accessible.name: tip
        ToolTip.text: tip
        ToolTip.visible: hovered
        ToolTip.delay: 400
    }

    // The design system's radio and checkbox draw an unselected ring in `border` over a `surface`
    // fill: on a framed card, itself `surface`, the ring all but vanishes. Inside a frame these
    // take the stronger tertiary border over the page's background, so every option reads as one.
    component FrameRadio: LogosRadioButton {
        // borderTertiary, or the same grey as text on a palette that predates it.
        borderColor: Theme.palette.borderTertiary !== undefined ? Theme.palette.borderTertiary : Theme.palette.textTertiary
        boxColor: Theme.palette.background
    }
    component FrameCheckbox: LogosCheckbox {
        // borderTertiary, or the same grey as text on a palette that predates it.
        borderColor: Theme.palette.borderTertiary !== undefined ? Theme.palette.borderTertiary : Theme.palette.textTertiary
        boxColor: Theme.palette.background
    }

    component HoverIcon: LogosIconButton {
        flat: true
        iconColor: isActive ? Theme.palette.text : Theme.palette.textTertiary
    }

    // ── helpers ───────────────────────────────────────────────────────────────────
    function sameHex(a, b) {
        if (!a || !b) return false
        return String(a).toLowerCase() === String(b).toLowerCase()
    }
    function shortAddr(a) {
        if (!a) return ""
        var s = String(a)
        return s.length > 12 ? s.substring(0, 6) + "…" + s.substring(s.length - 4) : s
    }
    function shortHash(h) {
        if (!h) return ""
        var s = String(h)
        return s.length > 14 ? s.substring(0, 8) + "…" + s.substring(s.length - 6) : s
    }
    function accountLabel(a) {
        if (!a) return ""
        var k = String(a).toLowerCase().replace(/^0x/, "")
        return accountLabels[k] !== undefined ? String(accountLabels[k]) : ""
    }
    // The wallet's rule: an account's own name, else its wallet's name and derivation
    // index, else nothing — never an invented "Account 2" that renumbers.
    function displayName(a) {
        var own = accountLabel(a)
        if (own.length) return own
        var w = a ? accountWallets[String(a).toLowerCase()] || accountWallets[a] : undefined
        if (w && w.wallet) return w.index !== undefined ? w.wallet + " #" + w.index : w.wallet
        return ""
    }
    function accountDisplay(a) {
        var n = displayName(a)
        return n.length ? n + " · " + shortAddr(a) : shortAddr(a)
    }
    // An account as the picker shows it: the roster's entry, else what this app knows of it.
    function accountEntry(a) {
        var e = Roster.find(accountRoster, a)
        if (e) return e
        var w = a ? accountWallets[String(a).toLowerCase()] || accountWallets[a] : undefined
        var entry = { key: String(a).toLowerCase(), family: "evm", address: a, label: accountLabel(a), holders: [] }
        if (w && w.wallet) entry.wallet = { name: w.wallet }
        if (w && w.index !== undefined) entry.path = "m/44'/60'/0'/0/" + w.index
        return entry
    }
    function accountIndex(a) {
        for (var i = 0; i < accounts.length; ++i)
            if (sameHex(accounts[i], a)) return i
        return -1
    }
    function tokenKey(t) {
        if (!t) return ""
        if (t.native === true) return "native"
        if (typeof t.address === "string" && t.address.length > 0) return t.address.toLowerCase()
        return t.symbol ? "sym:" + t.symbol : ""
    }
    function tokenByKey(key) {
        for (var i = 0; i < tokens.length; ++i)
            if (tokenKey(tokens[i]) === key) return tokens[i]
        for (var k = 0; k < catalogueTokens.length; ++k)
            if (tokenKey(catalogueTokens[k]) === key) return catalogueTokens[k]
        return null
    }
    // What uniswap_module is told: ether is "ETH", a token is its contract.
    function tokenWire(t) { return !t ? "" : t.native === true ? "ETH" : String(t.address || "") }
    function balanceField(t, field) {
        if (!t) return ""
        for (var i = 0; i < balances.length; ++i) {
            var b = balances[i]
            var match = t.native === true ? b.native === true
                      : (typeof b.address === "string" && sameHex(b.address, t.address))
            if (match && b[field] !== undefined) return String(b[field])
        }
        return ""
    }
    function balanceDisplay(t) { var v = balanceField(t, "display"); return v.length ? v : "—" }
    function balanceExact(t) { return balanceField(t, "exact") }
    // The wallet's provenance vocabulary, never the word "verified".
    function tokenSource(t) {
        if (!t) return "unknown"
        if (t.native === true) return "native"
        if (t.builtin === true) return "builtin"
        var s = typeof t.source === "string" ? t.source : ""
        return ["allowlist", "custom", "downloaded", "embedded", "enabled"].indexOf(s) >= 0
             ? s : "unknown"
    }
    function tokenSourceLabel(s) {
        if (s === "native") return "Network coin"
        if (s === "builtin") return "Built in"
        if (s === "allowlist") return "Wallet list"
        if (s === "custom") return "Added here"
        if (s === "downloaded") return "Fetched list"
        if (s === "embedded") return "Uniswap list"
        if (s === "enabled") return "Turned on here"
        return "Unknown source"
    }
    function tokenSourceColor(s) {
        if (s === "native" || s === "builtin" || s === "allowlist")
            return Theme.palette.textSecondary
        if (s === "unknown") return Theme.palette.error
        return Theme.palette.warning
    }
    function isEnabledToken(t) {
        for (var i = 0; i < tokens.length; ++i)
            if (tokenKey(tokens[i]) === tokenKey(t)) return true
        return false
    }
    // The picker's rows, appended a page at a time. A ListView handed a NEW array scrolls
    // back to its top, and a page lands while the user is at the bottom — so the model behind
    // the picker only grows in place, and starts over for a new answer.
    ListModel { id: pickerModel }
    onPickerTokensChanged: syncPickerModel()
    function syncPickerModel() {
        var rows = root.pickerTokens
        var grows = root.catalogue.appended === true && pickerModel.count > 0
                    && pickerModel.count <= rows.length
        if (!grows) pickerModel.clear()
        for (var i = pickerModel.count; i < rows.length; ++i)
            pickerModel.append(root.pickerRow(rows[i]))
    }
    // One row with every role present: a ListModel types a role on first sight, and the
    // native row has no address. The token itself is looked up again by key when picked.
    function pickerRow(t) {
        return { key: root.tokenKey(t), symbol: String(t.symbol || ""), name: String(t.name || ""),
                 address: typeof t.address === "string" ? t.address : "",
                 native: t.native === true, builtin: t.builtin === true,
                 source: typeof t.source === "string" ? t.source : "" }
    }
    // The picker's rows: the wallet's tokens first (they have balances), the catalogue after,
    // each contract once.
    readonly property var pickerTokens: {
        var seen = ({}), out = []
        for (var i = 0; i < tokens.length; ++i) {
            var k = tokenKey(tokens[i])
            if (!k || seen[k]) continue
            seen[k] = true
            out.push(tokens[i])
        }
        for (var c = 0; c < catalogueTokens.length; ++c) {
            var ck = tokenKey(catalogueTokens[c])
            if (!ck || seen[ck]) continue
            seen[ck] = true
            out.push(catalogueTokens[c])
        }
        return out
    }
    function routeLine(r) {
        if (!r || r.version === undefined) return ""
        var s = "Uniswap " + r.version
        if (r.version === "V3" && r.hops !== undefined && r.hops.length) {
            var fees = []
            for (var i = 0; i < r.hops.length; ++i)
                if (r.hops[i].fee !== undefined) fees.push((r.hops[i].fee / 10000) + "%")
            if (fees.length) s += " " + fees.join(" → ")
        }
        return r.viaWeth === true ? s + " · via WETH" : s
    }
    function impactText(bps) {
        if (bps === undefined || bps === null) return "—"
        return (bps / 100).toFixed(2) + "%"
    }
    function routeNote(r) {
        if (r === "verified") return "proof-backed."
        if (r === "proxied" || r === "direct") return "forwarded on trust, not proved."
        return "of unknown standing."
    }
    function chipState(verdict, route) {
        if (verdict.mode === undefined) return "hidden"
        if (verdict.mode === "off") return "hidden"
        if (verdict.mode === "unknown") return "unknown"
        return route === "verified" ? "verified" : "unverified"
    }
    function chipText(s) {
        return s === "verified" ? "Balances verified"
             : s === "unknown" ? "Verification unknown" : "Not verified"
    }
    function chipColor(s) {
        return s === "verified" ? Theme.palette.success
             : s === "unknown" ? Theme.palette.warning : Theme.palette.textSecondary
    }
    // eth_rpc's closed action set, word for word: an unknown word renders no hint at all.
    function actionHint(a) {
        if (a === "wait") return "The proxy is catching up. Figures return when it has."
        if (a === "install_or_load") return "Install and start the Verified Proxy module, then reopen this app."
        if (a === "open_verified_proxy") return "Open Verified Proxy and press Start."
        if (a === "restart_or_reload") return "Open Verified Proxy, press Stop then Start. If that does not help, reload the app."
        return ""
    }
    function statusText(s) { return s || "—" }
    function statusColor(s) {
        if (s === "confirmed") return Theme.palette.success
        if (s === "failed") return Theme.palette.error
        if (s === "stalled" || s === "blocked") return Theme.palette.warning
        return Theme.palette.textSecondary
    }
    // Who asked for a swap: the module that asked the backend, then the backend itself, which
    // is what the sender attests. A row recorded before the backend existed has no `via`.
    function askedBy(b) {
        var origin = b && b.origin !== undefined ? String(b.origin) : ""
        var via = b && b.via !== undefined ? String(b.via) : ""
        if (via.length && origin.length) return via + ", through " + origin
        return origin.length ? origin : "—"
    }
    // What a settled swap's receipt says arrived, as the backend read it off the logs (an ERC-20
    // Transfer, or EIP-7708's ether log). Empty when nothing measured it: quoted is not received.
    function receivedLine(b) {
        if (!b || b.receivedDisplay === undefined) return ""
        var m = b.swap ? b.swap : ({})
        return "received " + b.receivedDisplay + " " + (m.symbolOut || "")
    }
    function swapTitle(b) {
        var m = b && b.swap ? b.swap : ({})
        if (m.amountIn !== undefined && m.symbolIn !== undefined && m.symbolOut !== undefined)
            return "Swap " + units(m.amountIn, m.decimalsIn) + " " + m.symbolIn
                 + " for " + units(m.amountOut, m.decimalsOut) + " " + m.symbolOut
        return b && b.label ? String(b.label) : "Swap"
    }
    // A bounded token-unit display of a base-unit string, for rows whose backend carried no
    // display string. Truncated, never rounded up; five places; "<0.00001" for a dust amount.
    function units(base, decimals) {
        var s = String(base || "")
        if (!/^[0-9]+$/.test(s)) return "—"
        var d = decimals === undefined ? 18 : decimals
        while (s.length <= d) s = "0" + s
        var whole = s.substring(0, s.length - d)
        var frac = s.substring(s.length - d).replace(/0+$/, "")
        if (frac.length > 5) frac = frac.substring(0, 5).replace(/0+$/, "")
        if (whole === "0" && frac.length === 0) return d > 0 && /[1-9]/.test(s) ? "<0.00001" : "0"
        return frac.length ? whole + "." + frac : whole
    }
    // Base-unit arithmetic on decimal strings: a balance in wei outgrows a JS number, and Swap
    // max must come to the exact figure the field then holds. "" for anything not a number.
    function toBase(amount, decimals) {
        var s = String(amount || "").trim()
        if (!/^[0-9]*\.?[0-9]*$/.test(s) || !/[0-9]/.test(s)) return ""
        var d = decimals === undefined ? 18 : decimals
        var parts = s.split(".")
        var frac = (parts[1] || "")
        if (frac.length > d) return ""
        while (frac.length < d) frac += "0"
        return String((parts[0] || "") + frac).replace(/^0+(?=[0-9])/, "")
    }
    function fromBase(base, decimals) {
        var s = String(base || "")
        if (!/^[0-9]+$/.test(s)) return ""
        var d = decimals === undefined ? 18 : decimals
        while (s.length <= d) s = "0" + s
        var whole = s.substring(0, s.length - d).replace(/^0+(?=[0-9])/, "")
        var frac = s.substring(s.length - d).replace(/0+$/, "")
        return frac.length ? whole + "." + frac : whole
    }
    function cmpBase(a, b) {
        a = String(a).replace(/^0+(?=[0-9])/, ""); b = String(b).replace(/^0+(?=[0-9])/, "")
        if (a.length !== b.length) return a.length < b.length ? -1 : 1
        return a < b ? -1 : a > b ? 1 : 0
    }
    // a - b, or "" when b is more than a.
    function subBase(a, b) {
        if (!/^[0-9]+$/.test(String(a)) || !/^[0-9]+$/.test(String(b)) || cmpBase(a, b) < 0) return ""
        var x = String(a), y = String(b), out = "", borrow = 0
        while (y.length < x.length) y = "0" + y
        for (var i = x.length - 1; i >= 0; --i) {
            var dgt = Number(x[i]) - Number(y[i]) - borrow
            borrow = dgt < 0 ? 1 : 0
            out = String(dgt + (borrow ? 10 : 0)) + out
        }
        return out.replace(/^0+(?=[0-9])/, "")
    }
    // a × n for a small whole n (a gas limit).
    function mulBase(a, n) {
        if (!/^[0-9]+$/.test(String(a)) || !(n >= 0)) return ""
        var x = String(a), out = "", carry = 0
        for (var i = x.length - 1; i >= 0; --i) {
            var v = Number(x[i]) * n + carry
            out = String(v % 10) + out
            carry = Math.floor(v / 10)
        }
        return ((carry > 0 ? String(carry) : "") + out).replace(/^0+(?=[0-9])/, "")
    }
    // A swap's gas before any quote has priced one: a router swap from ether is one call, and
    // Uniswap's run 120k to 200k; kept back only until a quote names its own ceiling.
    readonly property int swapGasGuess: 300000

    function txWhen(ts) {
        if (!ts) return ""
        return Qt.formatDateTime(new Date(ts * 1000), "MMM d, HH:mm")
    }

    // ── navigation ────────────────────────────────────────────────────────────────
    function selectTab(i) {
        if (nav.depth > 1) nav.popToIndex(0, StackView.Immediate)
        tabs.currentIndex = i
        pages.currentIndex = i
    }
    function openSwapDetail(requestId) {
        if (nav.depth > 1) nav.popToIndex(0, StackView.Immediate)
        nav.pushItem(swapDetailComponent, { requestId: requestId })
    }
    function back() { if (nav.depth > 1) nav.popCurrentItem() }
    function swapByRequestId(id) {
        for (var i = 0; i < swaps.length; ++i)
            if (swaps[i].requestId === id) return swaps[i]
        return null
    }

    // ── the swap form's decisions, as functions the probe can call ───────────────
    // Why the button is off, in one line beside it; "" when it is on. The button itself keeps
    // its name, "Review swap", as the Bitcoin wallet's Review does. Ordered the way Uniswap's own
    // is: what is missing first, then what cannot be paid, then what could not be priced.
    function swapReason(state) {
        if (state === "noAccount")
            return root.accounts.length > 0 ? "Pick an account"
                 : root.lockedWallets.length > 0 ? "Unlock a wallet first" : "Add an account first"
        // No token to buy: the Buy card's own button already says "Select token".
        if (state === "selectToken") return ""
        if (state === "enterAmount") return "Enter an amount"
        if (state === "sameToken") return "Choose two different tokens"
        if (state === "insufficient") return "Insufficient " + swapPage.sellSymbol + " balance"
        if (state === "noGas") return "Not enough " + (root.nativeSymbol || "ETH") + " for gas"
        if (state === "noRoute") return "No route"
        if (state === "error") return "Could not quote"
        if (state === "feeError") return "Fee unavailable"
        if (state === "pricing") return "Pricing…"
        if (state === "acknowledge") return "Tick “I understand the price impact” first"
        if (state === "pending") return "Waiting for approval"
        return ""
    }
    // The state, from what the form and the quote say. Pure over its arguments, so the probe
    // drives it with a fabricated backend and asserts every row of the table.
    function swapState(haveAccount, sell, buy, amountUnits, q, loading, error, pending, acknowledged) {
        if (!haveAccount) return "noAccount"
        if (!sell || !buy) return "selectToken"
        if (root.tokenKey(sell) === root.tokenKey(buy)) return "sameToken"
        if (!amountUnits || !amountUnits.length || /^[0.]*$/.test(amountUnits)) return "enterAmount"
        if (pending) return "pending"
        if (q.ok === true) {
            if (q.insufficientBalance === true) return "insufficient"
            if (q.fee !== undefined && q.fee.ok !== true) {
                var e = q.fee.error !== undefined ? String(q.fee.error) : ""
                return /afford|balance|cover|insufficient/i.test(e) ? "noGas" : "feeError"
            }
            if (q.priceImpactBps !== undefined && q.priceImpactBps !== null
                && q.priceImpactBps >= root.severeImpactBps && !acknowledged) return "acknowledge"
            return "ready"
        }
        if (error && error.length) return /no route/i.test(error) ? "noRoute" : "error"
        return loading ? "pricing" : "unpriced"
    }
    // Uniswap's own thresholds: a warning colour from 3%, an acknowledgement from 5%.
    readonly property int warnImpactBps: 300
    readonly property int severeImpactBps: 500

    component TokenGlyph: Item {
        id: glyph
        property string symbol: ""
        implicitWidth: 28
        implicitHeight: 28
        Rectangle {
            anchors.fill: parent
            radius: width / 2
            color: Theme.colors.getColor(Theme.palette.primary, 0.18)
            LogosText {
                anchors.centerIn: parent
                textFormat: Text.PlainText
                text: (glyph.symbol || "?").substring(0, 1)
                color: Theme.palette.primary
                font.weight: Theme.typography.weightMedium
            }
        }
    }

    component DetailRow: RowLayout {
        id: row
        property string label: ""
        property string value: ""
        property string copyValue: ""
        property bool mono: false
        property color valueColor: Theme.palette.text
        Layout.fillWidth: true
        spacing: Theme.spacing.medium
        // A column of labels on a wide card; on a phone it gives the value its room.
        LogosText {
            text: row.label
            color: Theme.palette.textSecondary
            font.pixelSize: Theme.typography.secondaryText
            Layout.preferredWidth: 132
            Layout.maximumWidth: 132
            Layout.fillWidth: true
            // Level with a value's first line; centred on a copy button's.
            Layout.alignment: row.copyValue.length > 0 ? Qt.AlignVCenter : Qt.AlignTop
            wrapMode: Text.WordWrap
        }
        // The room left, right-aligned, and wrapped there: a value cut at the card's edge is a
        // figure nobody can read.
        LogosText {
            visible: row.copyValue.length === 0
            Layout.fillWidth: true
            textFormat: Text.PlainText
            text: row.value
            color: row.valueColor
            font.family: row.mono ? Theme.typography.mono : Theme.typography.publicSans
            horizontalAlignment: Text.AlignRight
            wrapMode: Text.Wrap
        }
        RowLayout {
            visible: row.copyValue.length > 0
            Layout.fillWidth: true
            spacing: Theme.spacing.small
            Item { Layout.fillWidth: true }
            // Already short (a short hash, an address, a figure): kept whole, at the end of the row.
            LogosSelectableText {
                text: row.value
                font.family: row.mono ? Theme.typography.mono : Theme.typography.publicSans
            }
            LogosCopyButton {
                ToolTip.text: "Copy"
                ToolTip.visible: hovered
                ToolTip.delay: 400
                objectName: row.objectName.length > 0 ? row.objectName + "Copy" : ""
                value: row.copyValue
                onCopied: function (v) { root.lastCopiedValue = v }
            }
        }
    }

    // A fee field in the Fee sheet: its name above it, its unit beside it.
    component FeeField: ColumnLayout {
        id: ff
        property string label: ""
        property string unit: ""
        property string fieldName: ""
        property alias text: ffInput.text
        property alias placeholder: ffInput.placeholderText
        property alias readOnly: ffInput.readOnly
        signal edited()
        Layout.fillWidth: true
        spacing: Theme.spacing.tiny
        LogosText {
            objectName: ff.fieldName + "Label"
            Layout.fillWidth: true
            textFormat: Text.PlainText
            wrapMode: Text.WordWrap
            text: ff.label
            color: Theme.palette.textSecondary
            font.pixelSize: Theme.typography.secondaryText
        }
        RowLayout {
            Layout.fillWidth: true
            spacing: Theme.spacing.small
            LogosTextField {
                id: ffInput
                objectName: ff.fieldName
                Layout.fillWidth: true
                onTextChanged: ff.edited()
            }
            LogosText {
                objectName: ff.fieldName + "Unit"
                Layout.preferredWidth: 36
                text: ff.unit
                color: Theme.palette.textSecondary
            }
        }
    }

    // The Fee sheet's Custom figures: max fee and priority fee in gwei, each call's gas limit, the
    // nonce. `custom` is Custom chosen: `prefill()` turns it on with the last priced quote's figures
    // (the two fees from the chosen tier's fee_module figures while nothing is quoted), editing any
    // field turns it on, `clear()` (a tier chosen) empties them and turns it off. `incomplete` is
    // Custom with a fee or a gas limit still empty: the sheet's Done waits on it, and closing the
    // sheet any other way puts back what was on when it opened. The nonce is optional and never
    // filled in here: a pinned nonce replaces a pending transaction, so it is only what the user
    // typed, and a sent swap clears it. Gas limits follow each new quote until the user types one. `overrides` is what the request carries, in
    // wei, as the kit's rules shape it.
    component SwapFeeOverrides: ColumnLayout {
        id: adv
        property var quote: ({})
        // The chosen tier as fee_module sent it: `{ maxFeePerGas, maxPriorityFeePerGas }` in wei,
        // or the max fee alone; the fees Custom starts from before any quote.
        property var tierFee: null
        property int calls: 1
        property var callLabels: []
        property bool custom: false
        property var gasTexts: []
        // Set while the fields are written here, not by the user: such a write selects nothing.
        property bool quiet: false
        // The quote's fees when the user first set one of the two, as the kit holds them: read
        // later they would come from a quote these very fields shape.
        property string heldFee: ""
        property string heldTip: ""

        readonly property var q: quote ? quote : ({})
        property var seen: ({})
        onQChanged: if (q.maxFeePerGas !== undefined) seen = q
        // Custom chosen before a quote named every figure (the gas limits and the nonce, or a fee
        // fee_module's tier left out): the first one that does fills the fields still empty.
        property bool awaiting: false
        onSeenChanged: if (custom) { noteEstimates(); if (awaiting) fillFromQuote(); else followQuote() }
        // Per call: the user typed this gas limit, so a new quote leaves it alone.
        property var gasTyped: []
        // Per call: the last estimate a quote made while the limit was not typed. Only untyped
        // limits are sent, so the backend estimates those; a typed one comes back as typed, and
        // comparing it with itself would never warn.
        property var gasEstimates: []
        function noteEstimates() {
            var limits = Fees.gasLimits(seen), e = gasEstimates.slice()
            for (var i = 0; i < calls; ++i)
                if (gasTyped[i] !== true && limits[i] !== undefined) e[i] = limits[i]
            gasEstimates = e
        }

        readonly property bool gasEmpty: {
            for (var i = 0; i < calls; ++i)
                if (!Fees.text(gasTexts[i]).length) return true
            return false
        }
        readonly property bool incomplete: custom
            && (!Fees.text(maxFee.text).length || !Fees.text(priorityFee.text).length || gasEmpty)
        // Only a quote knows the gas limits: still waiting for one means a token still to pick.
        // A field emptied by hand is only incomplete.
        readonly property bool needsQuote: incomplete && gasEmpty && awaiting
        // The gas limits the user typed below this quote's estimate: such a swap can run out of
        // gas and revert, and its fee is still paid.
        readonly property var lowGas: {
            var out = []
            if (!custom) return out
            var est = gasEstimates
            for (var i = 0; i < calls; ++i) {
                var t = Fees.text(gasTexts[i]), e = est[i]
                if (gasTyped[i] === true && /^[0-9]+$/.test(t) && e !== undefined && /^[0-9]+$/.test(String(e))
                        && Number(t) < Number(e))
                    out.push((calls > 1 ? (callLabels[i] || "Call " + (i + 1)) + ": " : "") + "estimate " + e)
            }
            return out
        }

        // Gwei as written ("1.7", "0.000000034") to wei, exactly; "" for anything else.
        function weiOf(g) {
            var s = Fees.text(g)
            var m = /^([0-9]*)(?:\.([0-9]{0,9}))?$/.exec(s)
            if (!m || String(m[1] + (m[2] || "")).length === 0) return ""
            var frac = m[2] || ""
            while (frac.length < 9) frac += "0"
            var w = String(m[1] + frac).replace(/^0+/, "")
            return w.length ? w : "0"
        }
        readonly property string feeWei: weiOf(maxFee.text)
        readonly property string tipWei: weiOf(priorityFee.text)
        // Only the limits the user typed go out: an untyped one is "" (null in the request), so the
        // backend estimates it and the next quote carries a fresh figure. Sending the prefilled
        // limits made every quote echo them back (the sender uses a caller's limit verbatim).
        readonly property var fields: ({ maxFee: feeWei, priorityFee: tipWei,
                                         gasLimits: gasTexts.slice(0, calls).map(function (t, i) { return gasTyped[i] === true ? t : "" }),
                                         nonce: nonce.text })
        readonly property var overrides: custom
            ? Fees.overrides(fields, { maxFeePerGas: heldFee, maxPriorityFeePerGas: heldTip }, calls) : ({})
        readonly property string error: {
            if (!custom) return ""
            if (Fees.text(maxFee.text).length && !feeWei.length) return "Max fee must be a number of gwei"
            if (Fees.text(priorityFee.text).length && !tipWei.length) return "Priority fee must be a number of gwei"
            return Fees.fieldError(fields, calls)
        }

        function edited() {
            if (quiet) return
            custom = true
            hold()
        }
        function hold() {
            if (!Fees.text(maxFee.text).length && !Fees.text(priorityFee.text).length) {
                heldFee = ""
                heldTip = ""
            } else if (!heldFee.length && !heldTip.length) {
                heldFee = seen.maxFeePerGas !== undefined ? String(seen.maxFeePerGas) : ""
                heldTip = seen.maxPriorityFeePerGas !== undefined ? String(seen.maxPriorityFeePerGas) : ""
            }
        }
        function setGas(i, t) {
            var g = gasTexts.slice()
            g[i] = t
            gasTexts = g
        }
        function markTyped(i, on) {
            var g = gasTyped.slice()
            g[i] = on
            gasTyped = g
        }
        // A sent swap used the pin: the next one takes the account's next nonce again.
        function clearNonce() {
            quiet = true
            nonce.text = ""
            quiet = false
        }
        function fill(fee, tip, limits, n) {
            quiet = true
            maxFee.text = fee
            priorityFee.text = tip
            for (var i = 0; i < gasFields.count; ++i) {
                gasFields.itemAt(i).text = limits[i] || ""
                setGas(i, limits[i] || "")
            }
            nonce.text = n
            quiet = false
        }
        function prefill() {
            if (custom) return
            // The fees: the live quote's, else the tier's as fee_module sent them, else the last
            // quote's (the live one is empty while it re-prices).
            var t = tierFee !== null && typeof tierFee === "object" ? tierFee : { maxFeePerGas: tierFee }
            var f = q.maxFeePerGas !== undefined ? q : Fees.text(t.maxFeePerGas).length ? t : seen
            fill(Fees.gwei(f.maxFeePerGas), Fees.gwei(f.maxPriorityFeePerGas), Fees.gasLimits(seen), "")
            gasTyped = []
            gasEstimates = Fees.gasLimits(seen).slice()
            heldFee = ""
            heldTip = ""
            hold()
            custom = true
            awaiting = incomplete
        }
        // What a quote named, into the fields still empty.
        function fillFromQuote() {
            var limits = Fees.gasLimits(seen)
            if (!limits.length) return
            quiet = true
            if (!Fees.text(maxFee.text).length) maxFee.text = Fees.gwei(seen.maxFeePerGas)
            if (!Fees.text(priorityFee.text).length) priorityFee.text = Fees.gwei(seen.maxPriorityFeePerGas)
            for (var i = 0; i < gasFields.count; ++i)
                if (!Fees.text(gasTexts[i]).length) {
                    gasFields.itemAt(i).text = limits[i] || ""
                    setGas(i, limits[i] || "")
                }
            quiet = false
            awaiting = false
        }
        // A new quote (other amount, pair or route): the gas limits the user did not type take
        // its estimates.
        function followQuote() {
            var limits = Fees.gasLimits(seen)
            if (!limits.length) return
            quiet = true
            for (var i = 0; i < gasFields.count; ++i)
                if (gasTyped[i] !== true && limits[i] !== undefined && (gasTexts[i] === undefined ? "" : String(gasTexts[i])) !== String(limits[i])) {
                    gasFields.itemAt(i).text = String(limits[i])
                    setGas(i, String(limits[i]))
                }
            quiet = false
        }
        function clear() {
            // Off first: emptying the fields re-quotes, and that quote must not refill them.
            custom = false
            awaiting = false
            fill("", "", [], "")
            gasTexts = []
            gasTyped = []
            gasEstimates = []
            heldFee = ""
            heldTip = ""
        }
        // What is on, to put back: the sheet takes one as it opens.
        function snapshot() {
            return { custom: custom, fee: maxFee.text, tip: priorityFee.text, gas: gasTexts.slice(0, calls),
                     nonce: nonce.text, heldFee: heldFee, heldTip: heldTip, calls: calls, incomplete: incomplete,
                     gasTyped: gasTyped.slice(), gasEstimates: gasEstimates.slice() }
        }
        // Back to a snapshot: its Custom if it was a whole one for these calls, else the tier.
        function restore(snap) {
            if (!snap || !snap.custom || snap.incomplete || snap.calls !== calls) {
                clear()
                return
            }
            fill(snap.fee, snap.tip, snap.gas, snap.nonce)
            gasTyped = snap.gasTyped || []
            gasEstimates = snap.gasEstimates || []
            heldFee = snap.heldFee
            heldTip = snap.heldTip
            custom = true
            awaiting = false
        }
        // Limits and a pin set for one set of calls must not land on another's: the next quote
        // names the new ones.
        onCallsChanged: {
            quiet = true
            for (var i = 0; i < gasFields.count; ++i) gasFields.itemAt(i).text = ""
            gasTexts = []
            gasTyped = []
            gasEstimates = []
            nonce.text = ""
            quiet = false
            awaiting = custom
        }

        Layout.fillWidth: true
        spacing: Theme.spacing.small
        visible: custom

        FeeField {
            id: maxFee
            label: "Max fee"
            unit: "gwei"
            fieldName: "maxFeeField"
            placeholder: adv.seen.maxFeePerGas !== undefined ? "suggested " + Fees.gwei(adv.seen.maxFeePerGas) : ""
            onEdited: adv.edited()
        }
        FeeField {
            id: priorityFee
            label: "Priority fee"
            unit: "gwei"
            fieldName: "maxPriorityFeeField"
            placeholder: adv.seen.maxPriorityFeePerGas !== undefined
                                   ? "suggested " + Fees.gwei(adv.seen.maxPriorityFeePerGas) : ""
            onEdited: adv.edited()
        }
        Repeater {
            id: gasFields
            model: adv.calls
            FeeField {
                readonly property string estimated: Fees.gasLimits(adv.seen)[index] || ""
                label: adv.calls > 1 ? (adv.callLabels[index] || "Call " + (index + 1)) + ": gas limit" : "Gas limit"
                unit: "gas"
                fieldName: adv.calls > 1 ? "gasLimitField_" + index : "gasLimitField"
                placeholder: estimated.length ? "estimated " + estimated : ""
                onEdited: {
                    adv.setGas(index, text)
                    if (!adv.quiet) adv.markTyped(index, Fees.text(text).length > 0)
                    adv.edited()
                }
            }
        }
        LogosText {
            objectName: "gasBelowEstimateNote"
            visible: adv.lowGas.length > 0
            Layout.fillWidth: true
            wrapMode: Text.WordWrap
            color: Theme.palette.warning
            text: "Below this quote's " + adv.lowGas.join(", ") + ": the swap can run out of gas and still pay the fee"
        }
        // Optional. A nonce replaces ONE pending transaction, so a send of several cannot take one.
        FeeField {
            id: nonce
            label: "Nonce"
            fieldName: "nonceField"
            readOnly: adv.calls > 1
            placeholder: adv.calls > 1
                ? Fees.nonces(adv.seen, adv.calls).join(", ") + ": a send of " + adv.calls + " cannot be pinned"
                : adv.seen.nonce !== undefined ? "optional, next is " + adv.seen.nonce : "optional"
            onEdited: adv.edited()
        }
        LogosText {
            objectName: "feeOverridesNote"
            Layout.fillWidth: true
            wrapMode: Text.WordWrap
            color: Theme.palette.textSecondary
            font.pixelSize: Theme.typography.secondaryText
            text: "Choosing Low, Market or Fast clears these."
        }
        // Why Done waits: a field still empty. Said under the fields, where they are filled in.
        LogosText {
            objectName: "customIncompleteNote"
            visible: adv.incomplete
            Layout.fillWidth: true
            wrapMode: Text.WordWrap
            color: Theme.palette.textSecondary
            text: "Fill in the fees and the gas limit" + (adv.calls > 1 ? "s" : "") + ", or pick Low, Market or Fast"
        }
        LogosText {
            objectName: "customNeedsQuoteNote"
            visible: adv.needsQuote
            Layout.fillWidth: true
            wrapMode: Text.WordWrap
            color: Theme.palette.textSecondary
            text: "Pick both tokens to get a quote first"
        }
        LogosText {
            objectName: "advancedError"
            visible: adv.error.length > 0
            Layout.fillWidth: true
            textFormat: Text.PlainText
            wrapMode: Text.WordWrap
            color: Theme.palette.error
            text: adv.error
        }
    }

    // Max slippage and the transaction deadline: in Settings, and in the Swap tab's Max slippage
    // sheet. Both copies read and write the same settings. `prefix` keeps their objectNames
    // apart ("" in Settings).
    component SwapPrefs: ColumnLayout {
        id: prefs
        property string prefix: ""
        // Off in the Max slippage sheet, whose title already says it.
        property bool heading: true
        function nm(n) { return prefix.length ? prefix + n.charAt(0).toUpperCase() + n.slice(1) : n }
        // Custom chosen here, before a figure for it is applied: the setting is still Auto.
        property bool customPicked: false
        readonly property bool customOn: root.settings.autoSlippage !== true || customPicked
        // A sheet closed with a field still focused never saw it finish: closing applies both.
        function applyFields() {
            slippageField.apply()
            deadlineField.apply()
        }
        // Custom: the current figure, selected, ready to be typed over.
        function pickCustom() {
            customPicked = true
            var i = slippageField.textInput
            if (!slippageField.text.trim().length) i.insert(0, (root.slippageBps / 100).toString())
            i.forceActiveFocus()
            i.selectAll()
        }
        spacing: Theme.spacing.small

        LogosText {
            visible: prefs.heading
            text: "Max slippage"
            font.weight: Theme.typography.weightMedium
        }
        // One line where it fits; on a phone the figure goes under the two choices.
        Flow {
            Layout.fillWidth: true
            spacing: Theme.spacing.medium
            FrameRadio {
                objectName: prefs.nm("slippageAuto")
                // As tall as the field, so a line of the three reads as one.
                height: slippageGroup.height
                text: "Auto (0.5%)"
                checkable: false
                checked: !prefs.customOn
                onClicked: {
                    prefs.customPicked = false
                    // A figure Custom put there and never applied goes with it.
                    slippageField.textInput.remove(0, slippageField.textInput.length)
                    if (root.ready) root.backend.setSettings(JSON.stringify({ autoSlippage: true, slippageBps: 50 }))
                }
            }
            FrameRadio {
                objectName: prefs.nm("slippageCustom")
                height: slippageGroup.height
                text: "Custom"
                checkable: false
                checked: prefs.customOn
                onClicked: prefs.pickCustom()
            }
            Row {
                id: slippageGroup
                spacing: Theme.spacing.small
                LogosTextField {
                    id: slippageField
                    objectName: prefs.nm("slippageField")
                    width: 96
                    placeholderText: "%"
                    text: root.settings.autoSlippage === true ? "" : (root.slippageBps / 100).toString()
                    // Applied when the field is left, not on every keystroke: "1." is not a slippage
                    // yet. LogosTextField wraps a TextInput and exposes it, so the signal is the inner
                    // item's. Left empty under Custom, it goes back to Auto.
                    function apply() {
                        if (!text.trim().length) {
                            var back = prefs.customOn
                            prefs.customPicked = false
                            if (back && root.ready)
                                root.backend.setSettings(JSON.stringify({ autoSlippage: true, slippageBps: 50 }))
                            return
                        }
                        prefs.customPicked = false
                        var pct = parseFloat(text)
                        if (isNaN(pct) || !root.ready) return
                        if (root.settings.autoSlippage !== true && Math.round(pct * 100) === root.slippageBps) return
                        root.backend.setSettings(JSON.stringify({ autoSlippage: false,
                                                                  slippageBps: Math.round(pct * 100) }))
                    }
                    Connections {
                        target: slippageField.textInput
                        function onEditingFinished() { slippageField.apply() }
                        // Typing a figure is choosing Custom.
                        function onTextEdited() { if (slippageField.text.trim().length) prefs.customPicked = true }
                    }
                }
                LogosText { anchors.verticalCenter: parent.verticalCenter; text: "%"; color: Theme.palette.textSecondary }
            }
        }
        LogosText {
            objectName: prefs.nm("slippageEmptyHint")
            visible: prefs.customOn && !slippageField.text.trim().length
            Layout.fillWidth: true
            wrapMode: Text.WordWrap
            color: Theme.palette.textSecondary
            font.pixelSize: Theme.typography.secondaryText
            text: "Left empty, max slippage goes back to Auto (0.5%)."
        }
        LogosText {
            objectName: prefs.nm("slippageNote")
            Layout.fillWidth: true
            wrapMode: Text.WordWrap
            color: root.slippageBps > 100 ? Theme.palette.warning : Theme.palette.textSecondary
            font.pixelSize: Theme.typography.secondaryText
            text: root.slippageBps > 100
                  ? "A high slippage lets a swap settle far below the quote."
                  : "The swap reverts if the rate moves more than this before it lands."
        }

        LogosText {
            Layout.topMargin: Theme.spacing.small
            text: "Transaction deadline"
            font.weight: Theme.typography.weightMedium
        }
        RowLayout {
            spacing: Theme.spacing.small
            LogosTextField {
                id: deadlineField
                objectName: prefs.nm("deadlineField")
                Layout.preferredWidth: 96
                text: root.deadlineMins.toString()
                function apply() {
                    var m = parseInt(text)
                    if (isNaN(m) || !root.ready || m === root.deadlineMins) return
                    root.backend.setSettings(JSON.stringify({ deadlineMins: m }))
                }
                Connections {
                    target: deadlineField.textInput
                    function onEditingFinished() { deadlineField.apply() }
                }
            }
            LogosText { text: "minutes"; color: Theme.palette.textSecondary }
        }
    }

    // One of the two cards: what you sell, what you buy. Both read alike: a heading, the amount
    // in the same framed field (the Buy one is the quote's result, not typed) with the token
    // button as tall as it, and the balance under them.
    component SwapCard: LogosFrame {
        id: card
        property string heading: ""
        property var token: null
        property bool editable: true
        property alias amountText: amountField.text
        property string amountDisplay: ""
        property string sideName: ""
        signal pickToken()
        // Swap max, as the Bitcoin wallet's Send max: a switch on its own line under the balance.
        // `maxLine` empty hides it; `maxAvailable` false shows it off and disabled.
        property string maxLine: ""
        property string maxNote: ""
        property bool maxOn: false
        property bool maxAvailable: false
        signal maxToggled()
        Layout.fillWidth: true
        contentItem: ColumnLayout {
            spacing: Theme.spacing.small
            LogosText {
                textFormat: Text.PlainText
                text: card.heading
                font.weight: Theme.typography.weightBold
            }
            RowLayout {
                Layout.fillWidth: true
                spacing: Theme.spacing.small
                LogosTextField {
                    id: amountField
                    objectName: card.sideName + "AmountField"
                    Layout.fillWidth: true
                    readOnly: !card.editable
                    placeholderText: "0"
                    font.pixelSize: Theme.typography.pageTitleText
                    Accessible.name: card.heading + " amount"
                }
                // The Buy field shows the quote's output and follows it.
                Binding {
                    target: amountField
                    property: "text"
                    value: card.amountDisplay
                    when: !card.editable
                }
                // A choice, not the page's action: secondary, with the dropdown's triangle.
                LogosButton {
                    id: tokenButton
                    objectName: card.sideName + "TokenButton"
                    // As tall as the amount field beside it, its ticker and triangle on the
                    // field's centre line: the padding is split evenly whatever height the
                    // field gives it (a design system whose button pads a fixed amount above
                    // its content otherwise leaves the content low in a taller button).
                    Layout.preferredHeight: amountField.height
                    Layout.alignment: Qt.AlignVCenter
                    topPadding: Math.max(0, (height - implicitContentHeight) / 2)
                    bottomPadding: topPadding
                    text: card.token ? String(card.token.symbol) : "Select token"
                    variant: LogosButton.Variant.Secondary
                    // The triangle's own box is square and centred on it (assets/), so it sits
                    // on the same line as the ticker.
                    trailingIcon.source: root.iconTriangleDown
                    trailingIcon.size: Theme.size.iconXSmall
                    // No token yet: "Select token ▾" in grey, a choice still to make, not a value.
                    trailingIcon.color: card.token ? Theme.palette.text : Theme.palette.textSecondary
                    onClicked: card.pickToken()
                    Binding {
                        target: tokenButton.labelItem
                        property: "color"
                        value: Theme.palette.textSecondary
                        when: !card.token && tokenButton.enabled
                    }
                }
            }
            RowLayout {
                Layout.fillWidth: true
                visible: card.token !== null
                spacing: Theme.spacing.small
                LogosText {
                    objectName: card.sideName + "Balance"
                    Layout.fillWidth: true
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    text: !card.token ? ""
                          : root.selected.length === 0
                            ? (root.accounts.length === 0 ? "Add an account to see the balance"
                                                          : "Pick an account to see the balance")
                            : "Balance: " + root.balanceDisplay(card.token)
                    color: Theme.palette.textSecondary
                    font.pixelSize: Theme.typography.secondaryText
                }
            }
            // Everything this account can sell, what it comes to, on a line of its own. On, the
            // amount goes into the field, which stays editable; another amount turns it off.
            LogosSwitch {
                objectName: card.sideName + "MaxSwitch"
                visible: card.editable && card.maxLine.length > 0
                text: card.maxLine
                checkable: false
                checked: card.maxOn
                enabled: card.maxAvailable || card.maxOn
                // The off track in the page's background: on a framed card the design system's
                // surface-coloured track is the card's own fill.
                trackColorOff: Theme.palette.background
                onClicked: card.maxToggled()
            }
            LogosText {
                objectName: card.sideName + "MaxNote"
                visible: card.editable && text.length > 0
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                textFormat: Text.PlainText
                color: Theme.palette.textSecondary
                font.pixelSize: Theme.typography.secondaryText
                text: card.maxNote
            }
        }
    }

    // The design system's page margin for this width (16 on a phone, 20 on a tablet, 40 on a
    // desktop); a host whose design system predates it gets the phone's.
    readonly property real pageMargin: typeof Theme.pageMargin === "function"
                                       ? Theme.pageMargin(root.width) : Theme.spacing.large

    ColumnLayout {
        anchors.fill: parent
        anchors.leftMargin: root.pageMargin
        anchors.rightMargin: root.pageMargin
        anchors.topMargin: Theme.spacing.large
        anchors.bottomMargin: Theme.spacing.large
        spacing: Theme.spacing.small

        // ── header, as the Ethereum and Bitcoin wallets: the title and its help on the left;
        // Accounts, the account picker and the network chip beside it, or under it on a phone ──
        LogosItemLayout {
            objectName: "uniswapHeader"
            Layout.fillWidth: true
            spacing: Theme.spacing.medium

            ColumnLayout {
                spacing: Theme.spacing.tiny / 2
                RowLayout {
                    Layout.fillWidth: true
                    spacing: Theme.spacing.small
                    LogosText {
                        objectName: "appTitle"
                        // Whole pixels: a layout rounds the width it gives, and a hair short wraps the line.
                        Layout.preferredWidth: Math.ceil(implicitWidth)
                        Layout.maximumWidth: Math.ceil(implicitWidth)
                        Layout.fillWidth: true
                        text: "Uniswap"
                        color: Theme.palette.text
                        font.pixelSize: Theme.typography.titleText
                        font.weight: Theme.typography.weightBold
                        wrapMode: Text.WordWrap
                    }
                    LogosInfoButton {
                        objectName: "appHelp"
                        title: "Uniswap"
                        Accessible.name: "Help: Uniswap"
                        text: "Swap one token for another on Uniswap, from your Ethereum accounts. Accounts come from "
                              + "your signer apps (Keystore, Keycard, a Keycard Shell); this app never holds their keys. "
                              + "Every swap is shown to you before it is sent, and approved in the signer that holds the "
                              + "account. The network is this app's own choice, from the networks enabled in Ethereum RPC. "
                              + "While every wallet is locked there is nothing to swap from: the locked wallets are listed "
                              + "by the app that unlocks them (Keystore, Keycard), each with its own Unlock."
                    }
                    Item { Layout.fillWidth: true }
                }
                LogosText {
                    objectName: "appSubtitle"
                    Layout.fillWidth: true
                    wrapMode: Text.WordWrap
                    text: "Swap tokens from your Ethereum accounts."
                    color: Theme.palette.textSecondary
                    font.pixelSize: Theme.typography.secondaryText
                }
            }

            meta: [
                // Kept in every state, the fully locked one included: it is where accounts are added.
                HoverIcon {
                    objectName: "manageAccountsButton"
                    Layout.alignment: Qt.AlignVCenter
                    size: Theme.size.controlSmall
                    iconSize: Theme.size.iconSmall
                    iconSource: LogosIcons.grid
                    Accessible.name: "Accounts"
                    ToolTip.text: "Accounts"
                    ToolTip.visible: hovered
                    ToolTip.delay: 400
                    onClicked: root.askFor("evm.accounts.manage", "No app on this device manages accounts.")
                },
                // The kit's one-line picker, as the wallets have it. Its dropdown ends with the
                // wallets still locked, one block per device app, each with its own Unlock. Under
                // the title it takes the line, and starts its own below the button rather than
                // shrinking past a readable name and address.
                Accounts.CompactAccountPicker {
                    id: accountPicker
                    objectName: "accountPicker"
                    visible: !root.noAccounts
                    Layout.alignment: Qt.AlignVCenter
                    Layout.preferredWidth: Math.min(320, root.width * 0.42)
                    Layout.minimumWidth: 160
                    Layout.maximumWidth: 320
                    Layout.fillWidth: true
                    entries: root.accountEntries
                    currentKey: root.selected
                    copyable: true
                    enabled: root.ready && root.accounts.length > 0
                    lockedWallets: root.lockedWallets
                    onPicked: function (entry) { if (root.ready) root.backend.selectAccount(entry.address) }
                    onCopied: function (v) { root.lastCopiedValue = v }
                    onUnlock: function (seeds) { root.unlockWallets(seeds) }
                },
                // This app's network, as a chip: it opens the Network sheet. Green on a mainnet,
                // orange on a test network.
                LogosBadge {
                    id: chainChip
                    objectName: "chainChip"
                    Layout.alignment: Qt.AlignVCenter
                    visible: root.ready
                    text: root.netKnown ? root.networkLabel() : "No network"
                    color: !root.netKnown ? Theme.palette.textSecondary
                           : root.isTestnet ? Theme.palette.accentOrange : Theme.palette.success
                    Accessible.role: Accessible.Button
                    Accessible.name: "Network: " + text
                    HoverHandler { id: chainChipHover; cursorShape: Qt.PointingHandCursor }
                    TapHandler { onTapped: networkSheet.open() }
                    ToolTip.visible: chainChipHover.hovered
                    ToolTip.text: "Change network"
                    ToolTip.delay: 400
                },
                LogosBadge {
                    objectName: "verifiedChip"
                    Layout.alignment: Qt.AlignVCenter
                    readonly property string chip: root.chipState(root.vp, root.balancesRoute)
                    visible: root.ready && chip !== "hidden"
                    text: root.chipText(chip)
                    color: root.chipColor(chip)
                }
            ]
        }
        // Fully locked only: one notice per device app, as the picker's footer groups them, so a
        // Keycard wallet sends the person to the Keycard app and a Keystore wallet to Keystore,
        // each with its own Unlock. With an account open, the same blocks live in the picker's
        // dropdown. The app's own, not the kit's LockedBanner, which names only "the Signer app".
        Repeater {
            objectName: "accountsLockedByDevice"
            model: root.fullyLocked ? Roster.lockedByDevice(root.lockedWallets) : []
            delegate: LogosNotice {
                required property var modelData
                readonly property string deviceKey: modelData.device.replace(/\s+/g, "")
                objectName: "accountsLocked_" + deviceKey
                Layout.fillWidth: true
                title: modelData.count === 1 ? "1 " + modelData.device + " wallet is locked"
                                             : modelData.count + " " + modelData.device + " wallets are locked"
                message: modelData.hint
                actions: [
                    LogosButton {
                        objectName: "accountsUnlock_" + deviceKey
                        variant: LogosButton.Variant.Primary
                        text: "Unlock"
                        onClicked: root.unlockWallets(modelData.seeds)
                    }
                ]
            }
        }
        // Why there is no swap form: there is no account to swap from until a wallet is unlocked.
        LogosText {
            objectName: "lockedStateNote"
            visible: root.fullyLocked
            Layout.fillWidth: true
            Layout.topMargin: Theme.spacing.small
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.WordWrap
            color: Theme.palette.textSecondary
            text: "Every wallet is locked, so there is no account to swap from. Unlock one and its accounts, "
                  + "balances and swaps show here."
        }
        LogosText {
            objectName: "unlockNote"
            visible: text.length > 0
            Layout.fillWidth: true
            textFormat: Text.PlainText
            wrapMode: Text.WordWrap
            color: Theme.palette.error
            text: root.unlockNote
        }
        Item { visible: root.fullyLocked; Layout.fillHeight: true }

        // A swap that needs an approval is two transactions in one request; a device that shows
        // what it signs takes one at a time, so an account only such devices hold can't sign it.
        LogosText {
            objectName: "accountBundleNote"
            visible: root.selectedEntry !== null && !Roster.signsBundles(root.selectedEntry)
            Layout.fillWidth: true
            text: "This account's signers take one transaction at a time, so a swap that needs an approval first can't be signed with it."
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            color: Theme.palette.textSecondary
            font.pixelSize: Theme.typography.secondaryText
        }

        LogosFrame {
            objectName: "verifiedBanner"
            Layout.fillWidth: true
            visible: root.ready && root.vp.blocking === true
            contentItem: ColumnLayout {
                spacing: Theme.spacing.tiny
                LogosText {
                    objectName: "verifiedBannerMessage"
                    Layout.fillWidth: true
                    textFormat: Text.PlainText
                    wrapMode: Text.WordWrap
                    color: Theme.palette.error
                    text: root.vp.message !== undefined ? root.vp.message : ""
                }
                LogosText {
                    objectName: "verifiedBannerAction"
                    Layout.fillWidth: true
                    textFormat: Text.PlainText
                    wrapMode: Text.WordWrap
                    color: Theme.palette.textSecondary
                    text: root.actionHint(root.vp.action)
                }
            }
        }

        RowLayout {
            objectName: "errorRow"
            Layout.fillWidth: true
            Layout.fillHeight: false
            visible: root.pageError.length > 0
            spacing: Theme.spacing.small
            LogosText {
                objectName: "errorLabel"
                Layout.fillWidth: true
                textFormat: Text.PlainText
                wrapMode: Text.WordWrap
                color: Theme.palette.error
                text: root.pageError
            }
            LogosButton {
                objectName: "errorRetryButton"
                enabled: root.ready
                text: "Retry"
                onClicked: root.backend.refresh()
            }
        }
        LogosText {
            objectName: "intentNote"
            Layout.fillWidth: true
            visible: root.intentNote.length > 0
            textFormat: Text.PlainText
            wrapMode: Text.WordWrap
            color: Theme.palette.textSecondary
            text: root.intentNote
        }

        // ── three sections ──
        LogosTabBar {
            id: tabs
            objectName: "tabs"
            Layout.fillWidth: true
            // Fully locked: nothing behind any tab has an account to show, so no tabs at all.
            visible: !root.fullyLocked
            onCurrentIndexChanged: root.selectTab(currentIndex)
            LogosTabButton { text: "Swap" }
            LogosTabButton { text: "Activity" }
            LogosTabButton { text: "Settings" }
        }

        LogosStackView {
            id: nav
            objectName: "nav"
            Layout.fillWidth: true
            Layout.fillHeight: true
            // The content column, capped and centred at 560 like the wallets, Keycard and Signer;
            // the tabs above stay full width.
            Layout.maximumWidth: 560
            Layout.alignment: Qt.AlignHCenter
            visible: !root.fullyLocked

            initialItem: Item {
                objectName: "home"
                StackLayout {
                    id: pages
                    objectName: "pages"
                    anchors.fill: parent

                    // ── Swap ──
                    Item {
                        id: swapPage
                        objectName: "swapPage"

                        property var sell: null
                        property var buy: null
                        readonly property string sellSymbol: sell ? String(sell.symbol) : ""
                        readonly property string buySymbol: buy ? String(buy.symbol) : ""
                        // Which card the picker is choosing for.
                        property string picking: "sell"
                        // The 5% acknowledgement, per quote: it is reset when the figures move.
                        property bool impactAcknowledged: false
                        property alias tier: tierGroup.tier
                        // The last priced swap's calls. Read off each quote, a re-price in flight
                        // would reset them, and with them the Advanced fields set for the calls.
                        property int calls: 1
                        property var callLabels: []

                        // ── Swap max, the Bitcoin wallet's Send max ──
                        property bool swapMax: false
                        // The amount typed before Swap max went on, put back when it goes off.
                        property string amountBeforeMax: ""
                        // Ether a swap from ether keeps back for its network fee: the largest fee
                        // ceiling a quote for this side has named (fee_module's maxFeePerGas × gas
                        // limit, the sum the sender checks the balance against), so the figure only
                        // grows while the quote re-prices and the field does not chase it. Before
                        // any quote, the chosen tier's max fee × a swap's gas.
                        property string feeReserveWei: ""
                        readonly property bool sellsNative: sell !== null && sell.native === true
                        readonly property int sellDecimals: sell && sell.decimals !== undefined ? sell.decimals : 18
                        readonly property string gasReserveWei: {
                            if (!sellsNative) return "0"
                            if (feeReserveWei.length) return feeReserveWei
                            var x = root.fees.tiers !== undefined && root.fees.tiers !== null ? root.fees.tiers[swapPage.tier] : undefined
                            var mf = x !== undefined && x !== null && typeof x === "object" ? x.maxFeePerGas : x
                            return Fees.isWhole(Fees.text(mf)) ? root.mulBase(Fees.text(mf), root.swapGasGuess) : ""
                        }
                        // The most the field can say, exactly; "" when it cannot be known or is nothing.
                        readonly property string maxValue: {
                            if (!sell || root.selected.length === 0) return ""
                            var exact = root.balanceExact(sell)
                            if (!exact.length) return ""
                            var bal = root.toBase(exact, sellDecimals)
                            if (!bal.length || gasReserveWei === "") return ""
                            var left = root.subBase(bal, gasReserveWei)
                            return left.length && /[1-9]/.test(left) ? root.fromBase(left, sellDecimals) : ""
                        }
                        readonly property string maxLine: {
                            if (!sell || root.selected.length === 0 || !root.balanceExact(sell).length) return ""
                            if (maxValue.length) return "Swap max: " + root.units(root.toBase(maxValue, sellDecimals), sellDecimals) + " " + sellSymbol
                            return "Swap max"
                        }
                        readonly property string maxNote: {
                            if (!sellsNative || !maxLine.length) return ""
                            if (gasReserveWei === "") return "Swap max waits for a fee to know how much " + sellSymbol + " to keep back."
                            if (!maxValue.length) return "Not enough " + sellSymbol + " to pay the network fee."
                            return swapMax ? "Keeps " + root.fromBase(gasReserveWei, 18) + " " + sellSymbol + " back for the network fee." : ""
                        }
                        function setSwapMax(on) {
                            if (on === swapMax) return
                            if (on) {
                                if (!maxValue.length) return
                                amountBeforeMax = sellCard.amountText
                                swapMax = true
                                sellCard.amountText = maxValue
                            } else {
                                swapMax = false
                                sellCard.amountText = amountBeforeMax
                                amountBeforeMax = ""
                            }
                        }
                        // Read off every quote that lands for ether out of this account, paired or
                        // not: a swap's gas hardly moves with its amount, and reading the paired one
                        // would move the field from inside the pairing.
                        function takeReserve() {
                            if (!sellsNative || root.quote.ok !== true || root.quote.fee === undefined
                                || root.quote.fee.ok === false) return
                            var r = root.j(root.quoteRequest, "{}")
                            if (r.tokenIn !== "ETH" || !root.sameHex(r.from, root.selected)) return
                            var c = Fees.text(root.quote.fee.feeCeilingWei)
                            if (Fees.isWhole(c) && (feeReserveWei === "" || root.cmpBase(c, feeReserveWei) > 0))
                                feeReserveWei = c
                        }
                        function dropMax() { swapMax = false; amountBeforeMax = ""; feeReserveWei = "" }
                        onMaxValueChanged: if (swapMax && maxValue.length) sellCard.amountText = maxValue
                        onSellChanged: dropMax()
                        onTierChanged: feeReserveWei = ""
                        Connections {
                            target: root
                            function onSelectedChanged() { swapPage.dropMax() }
                            function onNetChanged() { swapPage.dropMax() }
                            function onQuoteChanged() { swapPage.takeReserve() }
                            function onQuoteRequestChanged() { swapPage.takeReserve() }
                        }

                        // Picking the token the other side holds swaps the two, as Uniswap's own
                        // picker does, so the form never holds one token twice.
                        function selectToken(side, t) {
                            var other = side === "sell" ? swapPage.buy : swapPage.sell
                            if (t && other && root.tokenKey(t) === root.tokenKey(other)) {
                                flip()
                                return
                            }
                            if (side === "sell") swapPage.sell = t
                            else swapPage.buy = t
                        }
                        // The first enabled token that is not the other side, so a fresh screen
                        // already sells the network coin and buys nothing until one is picked.
                        function seedSell() {
                            if (swapPage.sell !== null) return
                            for (var i = 0; i < root.tokens.length; ++i) {
                                if (swapPage.buy && root.tokenKey(root.tokens[i]) === root.tokenKey(swapPage.buy)) continue
                                swapPage.sell = root.tokens[i]
                                return
                            }
                        }
                        function flip() {
                            var s = swapPage.sell
                            swapPage.sell = swapPage.buy
                            swapPage.buy = s
                            sellCard.amountText = swapForm.q.amountOutExact !== undefined
                                                  ? String(swapForm.q.amountOutExact) : ""
                        }
                        function clearForm() {
                            swapPage.dropMax()
                            sellCard.amountText = ""
                            swapPage.impactAcknowledged = false
                        }
                        onVisibleChanged: {
                            if (!root.ready) return
                            if (visible) { seedSell(); swapForm.reprice() }
                            root.backend.setQuoteAutoRefresh(visible)
                        }
                        Connections {
                            target: root
                            function onTokensChanged() { swapPage.seedSell() }
                        }

                        ColumnLayout {
                            anchors.fill: parent
                            spacing: 0

                            LogosScrollView {
                                id: swapScroll
                                objectName: "swapScroll"
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                contentWidth: availableWidth
                                // Vertical only: a host design system whose horizontal bar is shown as needed
                                // drew its empty handle as a stray dot at the bottom left.
                                ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
                                ScrollBar.horizontal.visible: false

                                ColumnLayout {
                                    id: swapForm
                                    objectName: "swapForm"
                                    width: swapScroll.availableWidth
                                    spacing: Theme.spacing.small

                                    function request() {
                                        var r = {
                                            from: root.selected,
                                            tokenIn: root.tokenWire(swapPage.sell),
                                            tokenOut: root.tokenWire(swapPage.buy),
                                            symbolIn: swapPage.sellSymbol,
                                            symbolOut: swapPage.buySymbol,
                                            decimalsIn: swapPage.sell && swapPage.sell.decimals !== undefined
                                                        ? swapPage.sell.decimals : 18,
                                            decimalsOut: swapPage.buy && swapPage.buy.decimals !== undefined
                                                         ? swapPage.buy.decimals : 18,
                                            amountUnits: sellCard.amountText.trim(),
                                            tier: swapPage.tier,
                                            slippageBps: root.slippageBps,
                                            deadlineMins: root.deadlineMins
                                        }
                                        var o = advanced.overrides
                                        if (o.maxFeePerGas !== undefined) {
                                            r.maxFeePerGas = o.maxFeePerGas
                                            r.maxPriorityFeePerGas = o.maxPriorityFeePerGas
                                        }
                                        if (o.gasLimits !== undefined) r.gasLimits = o.gasLimits
                                        if (o.nonce !== undefined) r.nonce = o.nonce
                                        return JSON.stringify(r)
                                    }
                                    readonly property string formRequest: request()
                                    onQChanged: {
                                        if (q.ok !== true || q.calls === undefined) return
                                        swapPage.calls = Math.max(1, q.calls.length)
                                        swapPage.callLabels = q.calls.map(function (c) { return c.label || c.kind || "" })
                                    }
                                    readonly property var q: root.quoteRequest.length > 0
                                                             && root.quoteRequest === swapForm.formRequest
                                                             ? root.quote : ({})
                                    readonly property string state: root.swapState(
                                        root.selected.length > 0, swapPage.sell, swapPage.buy,
                                        sellCard.amountText.trim(), swapForm.q, root.quoteLoading,
                                        root.ready ? root.backend.swapError : "", root.swapPending,
                                        swapPage.impactAcknowledged)
                                    readonly property bool severe: q.priceImpactBps !== undefined
                                        && q.priceImpactBps !== null && q.priceImpactBps >= root.severeImpactBps
                                    readonly property bool warn: q.priceImpactBps !== undefined
                                        && q.priceImpactBps !== null && q.priceImpactBps >= root.warnImpactBps

                                    function reprice() { if (root.ready) root.backend.quote(swapForm.formRequest) }
                                    onFormRequestChanged: {
                                        swapPage.impactAcknowledged = false
                                        if (swapPage.visible) reprice()
                                    }

                                    SwapCard {
                                        id: sellCard
                                        objectName: "sellCard"
                                        sideName: "sell"
                                        heading: "Sell"
                                        token: swapPage.sell
                                        editable: true
                                        onPickToken: { swapPage.picking = "sell"; tokenPicker.open() }
                                        maxLine: swapPage.maxLine
                                        maxNote: swapPage.maxNote
                                        maxOn: swapPage.swapMax
                                        maxAvailable: swapPage.maxValue.length > 0
                                        onMaxToggled: swapPage.setSwapMax(!swapPage.swapMax)
                                        // Editable under Swap max too: another amount turns it off.
                                        onAmountTextChanged: if (swapPage.swapMax && amountText !== swapPage.maxValue) {
                                            swapPage.swapMax = false
                                            swapPage.amountBeforeMax = ""
                                        }
                                    }
                                    // Swaps the two sides; the quoted output becomes the amount sold. A
                                    // plain down arrow in the full text colour on the raised pill, as
                                    // Uniswap's own: the old double chevron in secondary grey was all but
                                    // invisible on the dark page.
                                    LogosIconButton {
                                        id: flipButton
                                        objectName: "flipButton"
                                        Layout.alignment: Qt.AlignHCenter
                                        Layout.topMargin: -Theme.spacing.tiny
                                        Layout.bottomMargin: -Theme.spacing.tiny
                                        size: Theme.size.controlMedium
                                        iconSize: Theme.size.iconMedium
                                        iconSource: root.iconArrowDown
                                        iconColor: Theme.palette.text
                                        enabled: swapPage.sell !== null || swapPage.buy !== null
                                        Accessible.name: "Swap sell and buy"
                                        ToolTip.text: "Swap sell and buy"
                                        ToolTip.visible: hovered
                                        ToolTip.delay: 400
                                        onClicked: swapPage.flip()
                                    }
                                    SwapCard {
                                        id: buyCard
                                        objectName: "buyCard"
                                        sideName: "buy"
                                        heading: "Buy"
                                        token: swapPage.buy
                                        editable: false
                                        amountDisplay: swapForm.q.amountOutDisplay !== undefined
                                                       ? String(swapForm.q.amountOutDisplay) : ""
                                        onPickToken: { swapPage.picking = "buy"; tokenPicker.open() }
                                    }

                                    // The quote, framed: the rate, and everything under it.
                                    LogosFrame {
                                        objectName: "quoteCard"
                                        visible: swapForm.q.ok === true
                                        Layout.fillWidth: true
                                        contentItem: ColumnLayout {
                                            spacing: Theme.spacing.tiny
                                            LogosText {
                                                objectName: "rateLine"
                                                visible: swapForm.q.ok === true && swapForm.q.rate !== undefined
                                                Layout.fillWidth: true
                                                textFormat: Text.PlainText
                                                font.weight: Theme.typography.weightMedium
                                                text: "1 " + swapPage.sellSymbol + " = " + swapForm.q.rate + " " + swapPage.buySymbol
                                            }
                                            ColumnLayout {
                                                objectName: "quoteDetails"
                                                Layout.fillWidth: true
                                                spacing: Theme.spacing.tiny
                                                DetailRow {
                                                    objectName: "minReceivedRow"
                                                    label: "Minimum received"
                                                    value: (swapForm.q.amountOutMinDisplay || "—") + " " + swapPage.buySymbol
                                                }
                                                DetailRow {
                                                    objectName: "impactRow"
                                                    label: "Price impact"
                                                    value: root.impactText(swapForm.q.priceImpactBps)
                                                    valueColor: swapForm.severe ? Theme.palette.error
                                                              : swapForm.warn ? Theme.palette.warning : Theme.palette.text
                                                }
                                                DetailRow {
                                                    objectName: "routeRow"
                                                    label: "Route"
                                                    value: root.routeLine(swapForm.q.route)
                                                }
                                                DetailRow {
                                                    objectName: "feeTierRow"
                                                    label: "Pool fee"
                                                    value: swapForm.q.feeBps !== undefined ? (swapForm.q.feeBps / 100) + "%" : "—"
                                                }
                                                DetailRow {
                                                    objectName: "slippageRow"
                                                    label: "Max slippage"
                                                    value: (root.slippageBps / 100) + "%"
                                                }
                                                DetailRow {
                                                    objectName: "approvalRow"
                                                    visible: swapForm.q.needsApproval === true
                                                    label: "Approval"
                                                    value: swapForm.q.approval === "resetThenSet"
                                                           ? "Reset and approve " + swapPage.sellSymbol + " first"
                                                           : "Approve " + swapPage.sellSymbol + " first"
                                                }
                                                LogosText {
                                                    objectName: "quoteRouteNote"
                                                    visible: root.verificationOn
                                                    Layout.fillWidth: true
                                                    wrapMode: Text.WordWrap
                                                    color: Theme.palette.textSecondary
                                                    font.pixelSize: Theme.typography.secondaryText
                                                    text: "Quote figures are " + root.routeNote(swapForm.q.rpcRoute)
                                                }
                                            }
                                        }
                                    }

                                    // The fee and the slippage, one framed line: what each is now, and a
                                    // pencil that opens its sheet. The tiers, the sender's figures and the
                                    // overrides are in the Fee sheet; slippage and the deadline in theirs.
                                    LogosFrame {
                                        objectName: "feeCard"
                                        Layout.fillWidth: true
                                        contentItem: Flow {
                                            spacing: Theme.spacing.large
                                            RowLayout {
                                                spacing: Theme.spacing.tiny
                                                LogosText {
                                                    objectName: "feeSummary"
                                                    textFormat: Text.PlainText
                                                    text: root.feeSummaryText
                                                }
                                                LogosSpinner {
                                                    objectName: "feeTiersSpinner"
                                                    implicitWidth: Theme.size.iconSmall
                                                    implicitHeight: Theme.size.iconSmall
                                                    visible: root.feesPending
                                                    running: visible
                                                    ringColor: Theme.palette.textSecondary
                                                }
                                                EditIcon {
                                                    objectName: "feeEditButton"
                                                    tip: "Change the fee"
                                                    onClicked: feeSheet.open()
                                                }
                                            }
                                            RowLayout {
                                                spacing: Theme.spacing.tiny
                                                LogosText {
                                                    objectName: "slippageSummary"
                                                    textFormat: Text.PlainText
                                                    text: root.slippageSummaryText
                                                }
                                                EditIcon {
                                                    objectName: "slippageEditButton"
                                                    tip: "Change max slippage"
                                                    onClicked: slippageSheet.open()
                                                }
                                            }
                                        }
                                    }

                                    LogosText {
                                        objectName: "quotePricingNote"
                                        visible: root.quoteLoading && swapForm.q.ok !== true
                                        color: Theme.palette.textSecondary
                                        text: "Pricing…"
                                    }
                                    LogosText {
                                        objectName: "quoteStaleNote"
                                        visible: root.quoteStale && swapForm.q.ok === true
                                        Layout.fillWidth: true
                                        wrapMode: Text.WordWrap
                                        color: Theme.palette.warning
                                        text: "The quote could not be refreshed. The swap is re-quoted when you confirm it."
                                    }
                                    LogosText {
                                        objectName: "impactWarning"
                                        visible: swapForm.severe
                                        Layout.fillWidth: true
                                        wrapMode: Text.WordWrap
                                        color: Theme.palette.error
                                        text: "This swap moves the price by " + root.impactText(swapForm.q.priceImpactBps)
                                              + ". You would receive much less than the current rate."
                                    }
                                    LogosCheckbox {
                                        id: impactCheck
                                        objectName: "impactAcknowledge"
                                        visible: swapForm.severe
                                        text: "I understand the price impact"
                                        checked: swapPage.impactAcknowledged
                                        onToggled: swapPage.impactAcknowledged = checked
                                    }
                                    LogosText {
                                        objectName: "swapErrorLabel"
                                        visible: text.length > 0
                                        Layout.fillWidth: true
                                        textFormat: Text.PlainText
                                        wrapMode: Text.WordWrap
                                        color: Theme.palette.error
                                        text: root.swapPageError
                                    }
                                    // Room under the last card, so it never sits flush on the action bar.
                                    Item { implicitHeight: Theme.spacing.small }
                                }
                            }

                            // The page's one primary action, pinned under the form: always named "Review swap", the
                            // reason beside it while it is off. However long the quote and the fee make the form,
                            // the button stays on screen and the form scrolls above it.
                            Rectangle {
                                id: swapActionBar
                                objectName: "swapActionBar"
                                Layout.fillWidth: true
                                implicitHeight: swapActionRow.implicitHeight + Theme.spacing.medium
                                color: Theme.palette.background
                                // A hairline over it, where the form scrolls under.
                                Rectangle {
                                    anchors.top: parent.top
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    height: Theme.size.borderWidth
                                    color: Theme.palette.border
                                }
                                // The reason beside the button, or over it on a phone, where the
                                // button takes the line.
                                LogosItemLayout {
                                    id: swapActionRow
                                    objectName: "swapActionRow"
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.bottom: parent.bottom
                                    spacing: Theme.spacing.small
                                    LogosText {
                                        id: swapReasonLabel
                                        objectName: "swapReason"
                                        visible: text.length > 0
                                        horizontalAlignment: Text.AlignRight
                                        textFormat: Text.PlainText
                                        wrapMode: Text.WordWrap
                                        color: Theme.palette.textSecondary
                                        // An override the Fee sheet refuses holds the button; the
                                        // sheet says why, this only where to look.
                                        text: swapForm.state === "ready" && advanced.error.length > 0
                                              ? "Fix the fee you set" : root.swapReason(swapForm.state)
                                    }
                                    meta: [
                                        LogosSpinner {
                                            objectName: "swapSubmitSpinner"
                                            Layout.alignment: Qt.AlignVCenter
                                            implicitWidth: Theme.size.iconMedium
                                            implicitHeight: Theme.size.iconMedium
                                            visible: root.submitting
                                            running: visible
                                            ringColor: Theme.palette.textSecondary
                                        },
                                        LogosButton {
                                            objectName: "swapButton"
                                            Layout.preferredWidth: 220
                                            Layout.fillWidth: true
                                            variant: LogosButton.Variant.Primary
                                            text: "Review swap"
                                            enabled: root.ready && !root.submitting
                                                     && swapForm.state === "ready" && advanced.error.length === 0
                                            onClicked: reviewDialog.open()
                                        }
                                    ]
                                }
                            }
                        }
                    }

                    // ── Activity: this app's swaps ──
                    Item {
                        objectName: "activityPage"
                        ColumnLayout {
                            anchors.fill: parent
                            spacing: Theme.spacing.tiny
                            LogosText {
                                objectName: "sweepNote"
                                visible: root.sweeping
                                Layout.fillWidth: true
                                color: Theme.palette.textSecondary
                                font.pixelSize: Theme.typography.secondaryText
                                text: "Checking for confirmations…"
                            }
                            Item {
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                LogosText {
                                    objectName: "swapsEmpty"
                                    anchors.centerIn: parent
                                    visible: root.swapsKnown && root.swaps.length === 0
                                    text: "No swaps yet"
                                    color: Theme.palette.textSecondary
                                }
                                ColumnLayout {
                                    objectName: "swapsUnknown"
                                    anchors.centerIn: parent
                                    spacing: Theme.spacing.small
                                    visible: !root.swapsKnown
                                    LogosSpinner {
                                        Layout.alignment: Qt.AlignHCenter
                                        implicitWidth: Theme.size.controlXSmall
                                        implicitHeight: Theme.size.controlXSmall
                                        visible: root.dataLoading
                                        running: visible
                                        ringColor: Theme.palette.textSecondary
                                    }
                                    LogosText {
                                        objectName: "swapsUnknownNote"
                                        Layout.alignment: Qt.AlignHCenter
                                        text: root.dataLoading ? "Loading swaps…" : "—"
                                        color: Theme.palette.textSecondary
                                    }
                                }
                                // One card per swap, as the Bitcoin wallet's Activity; a card opens
                                // into the swap's own screen.
                                LogosListView {
                                    objectName: "swapsList"
                                    anchors.fill: parent
                                    visible: root.swaps.length > 0
                                    clip: true
                                    model: root.swaps
                                    spacing: Theme.spacing.small
                                    delegate: LogosFrame {
                                        id: swapRow
                                        objectName: "swapRow_" + modelData.requestId
                                        width: ListView.view ? ListView.view.width : 0
                                        Accessible.role: Accessible.Button
                                        Accessible.name: root.swapTitle(modelData)
                                        HoverHandler { cursorShape: Qt.PointingHandCursor }
                                        TapHandler { onTapped: root.openSwapDetail(modelData.requestId) }
                                        contentItem: ColumnLayout {
                                            spacing: Theme.spacing.tiny
                                            // The status beside the title, under it on a phone.
                                            LogosItemLayout {
                                                Layout.fillWidth: true
                                                spacing: Theme.spacing.small
                                                LogosText {
                                                    objectName: "swapTitle_" + modelData.requestId
                                                    textFormat: Text.PlainText
                                                    text: root.swapTitle(modelData)
                                                    font.weight: Theme.typography.weightMedium
                                                    wrapMode: Text.Wrap
                                                }
                                                meta: LogosBadge {
                                                    objectName: "swapStatus_" + modelData.requestId
                                                    text: root.statusText(modelData.status)
                                                    color: root.statusColor(modelData.status)
                                                }
                                            }
                                            RowLayout {
                                                Layout.fillWidth: true
                                                spacing: Theme.spacing.small
                                                LogosText {
                                                    objectName: "swapWhen_" + modelData.requestId
                                                    Layout.fillWidth: true
                                                    textFormat: Text.PlainText
                                                    wrapMode: Text.Wrap
                                                    color: Theme.palette.textSecondary
                                                    font.pixelSize: Theme.typography.secondaryText
                                                    text: root.txWhen(modelData.timestamp)
                                                          + (modelData.legs !== undefined && modelData.legs.length > 1
                                                             ? " · " + modelData.legs.length + " transactions" : "")
                                                          + (root.receivedLine(modelData).length
                                                             ? " · " + root.receivedLine(modelData) : "")
                                                }
                                                LogosButton {
                                                    objectName: "swapDetails_" + modelData.requestId
                                                    compact: true
                                                    text: "Details"
                                                    onClicked: root.openSwapDetail(modelData.requestId)
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // ── Settings, in framed blocks ──
                    Item {
                        objectName: "settingsPage"
                        LogosScrollView {
                            id: settingsScroll
                            anchors.fill: parent
                            contentWidth: availableWidth
                            ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
                            ScrollBar.horizontal.visible: false
                            ColumnLayout {
                                width: settingsScroll.availableWidth
                                spacing: Theme.spacing.small

                                LogosFrame {
                                    objectName: "settingsSwapCard"
                                    Layout.fillWidth: true
                                    contentItem: SwapPrefs { prefix: "" }
                                }

                                LogosFrame {
                                    objectName: "settingsLinksCard"
                                    Layout.fillWidth: true
                                    contentItem: ColumnLayout {
                                        spacing: 0
                                        LogosText {
                                            text: "Managed in other apps"
                                            font.weight: Theme.typography.weightBold
                                        }
                                        LogosItemDelegate {
                                            objectName: "tokenListsEntry"
                                            Layout.fillWidth: true
                                            text: "Token lists"
                                            onClicked: root.askFor("evm.token_lists.configure",
                                                                   "No app on this device manages token lists.")
                                        }
                                        LogosItemDelegate {
                                            objectName: "accountsEntry"
                                            Layout.fillWidth: true
                                            text: "Accounts"
                                            onClicked: root.askFor("evm.accounts.manage",
                                                                   "No app on this device manages accounts.")
                                        }
                                    }
                                }
                                LogosText {
                                    objectName: "settingsNote"
                                    Layout.fillWidth: true
                                    wrapMode: Text.WordWrap
                                    color: Theme.palette.textSecondary
                                    font.pixelSize: Theme.typography.secondaryText
                                    text: "This app's network is chosen from the chip in the header. "
                                          + "Slippage, deadline, and that choice are kept for this session."
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // ── a swap's own screen ──────────────────────────────────────────────────────
    Component {
        id: swapDetailComponent
        Item {
            id: swapDetail
            objectName: "swapDetailPage"
            property string requestId: ""
            readonly property var bundle: root.swapByRequestId(requestId) || ({})
            readonly property var meta: bundle.swap !== undefined ? bundle.swap : ({})
            readonly property var legs: bundle.legs !== undefined ? bundle.legs : []

            LogosScrollView {
                anchors.fill: parent
                contentWidth: availableWidth
                ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
                ScrollBar.horizontal.visible: false
                ColumnLayout {
                    width: parent.width
                    spacing: Theme.spacing.small
                    // Back, the swap wrapped beside it, and its status beside that or under it.
                    LogosItemLayout {
                        Layout.fillWidth: true
                        spacing: Theme.spacing.small
                        leading: HoverIcon {
                            objectName: "swapDetailBackButton"
                            size: Theme.size.controlSmall
                            iconSize: Theme.size.iconSmall
                            iconSource: root.iconArrowLeft
                            Accessible.name: "Back"
                            onClicked: root.back()
                        }
                        LogosText {
                            objectName: "swapDetailTitle"
                            textFormat: Text.PlainText
                            text: root.swapTitle(swapDetail.bundle)
                            font.pixelSize: Theme.typography.panelTitleText
                            font.weight: Theme.typography.weightMedium
                            wrapMode: Text.Wrap
                        }
                        meta: LogosBadge {
                            objectName: "swapDetailStatus"
                            text: root.statusText(swapDetail.bundle.status)
                            color: root.statusColor(swapDetail.bundle.status)
                        }
                    }
                    LogosFrame {
                        Layout.fillWidth: true
                        contentItem: ColumnLayout {
                            spacing: Theme.spacing.tiny
                            DetailRow {
                                objectName: "swapDetailSold"
                                label: "Sold"
                                value: root.units(swapDetail.meta.amountIn, swapDetail.meta.decimalsIn) + " " + (swapDetail.meta.symbolIn || "")
                            }
                            DetailRow {
                                objectName: "swapDetailBought"
                                label: "Quoted"
                                value: root.units(swapDetail.meta.amountOut, swapDetail.meta.decimalsOut) + " " + (swapDetail.meta.symbolOut || "")
                            }
                            DetailRow {
                                objectName: "swapDetailMin"
                                label: "Minimum"
                                value: root.units(swapDetail.meta.amountOutMin, swapDetail.meta.decimalsOut) + " " + (swapDetail.meta.symbolOut || "")
                            }
                            DetailRow {
                                objectName: "swapDetailReceived"
                                visible: swapDetail.bundle.receivedDisplay !== undefined
                                label: "Received"
                                value: (swapDetail.bundle.receivedDisplay || "") + " " + (swapDetail.meta.symbolOut || "")
                                copyValue: swapDetail.bundle.receivedExact || ""
                            }
                            DetailRow {
                                objectName: "swapDetailRoute"
                                label: "Route"
                                value: root.routeLine(swapDetail.meta.route)
                            }
                            DetailRow {
                                objectName: "swapDetailOrigin"
                                label: "Asked by"
                                value: root.askedBy(swapDetail.bundle)
                            }
                        }
                    }
                    LogosText {
                        text: "Transactions"
                        color: Theme.palette.textSecondary
                        font.pixelSize: Theme.typography.secondaryText
                    }
                    Repeater {
                        model: swapDetail.legs
                        LogosFrame {
                            Layout.fillWidth: true
                            contentItem: ColumnLayout {
                                spacing: Theme.spacing.tiny
                                LogosItemLayout {
                                    Layout.fillWidth: true
                                    spacing: Theme.spacing.small
                                    LogosText {
                                        objectName: "swapLegLabel_" + index
                                        textFormat: Text.PlainText
                                        text: (index + 1) + ". " + (modelData.label || "")
                                        wrapMode: Text.Wrap
                                    }
                                    meta: LogosBadge {
                                        objectName: "swapLegStatus_" + index
                                        text: root.statusText(modelData.status)
                                        color: root.statusColor(modelData.status)
                                    }
                                }
                                DetailRow {
                                    objectName: "swapLegHash_" + index
                                    label: "Hash"
                                    mono: true
                                    value: modelData.hash ? root.shortHash(modelData.hash) : "—"
                                    copyValue: modelData.hash || ""
                                }
                                DetailRow {
                                    objectName: "swapLegTo_" + index
                                    label: "Contract"
                                    mono: true
                                    value: root.shortAddr(modelData.to)
                                    copyValue: modelData.to || ""
                                }
                                DetailRow {
                                    objectName: "swapLegFee_" + index
                                    label: "Fee"
                                    value: modelData.feeWeiDisplay !== undefined
                                           ? modelData.feeWeiDisplay + " " + (modelData.nativeSymbol || "")
                                           : modelData.feeCeilingWeiDisplay !== undefined
                                             ? "up to " + modelData.feeCeilingWeiDisplay + " " + (modelData.nativeSymbol || "")
                                             : "—"
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // ── the Network sheet, opened from the header chip ───────────────────────────
    // This app's own choice, from the networks enabled in Ethereum RPC that Uniswap is on.
    component NetworkChoice: FrameRadio {
        required property var modelData
        objectName: "networkRow_" + modelData.chainId
        Layout.fillWidth: true
        text: root.networkChoiceLabel(modelData)
        checkable: false
        checked: modelData.chainId === root.net.chainId
        onClicked: {
            if (root.ready && !checked) root.backend.selectNetwork(modelData.chainId)
            networkSheet.close()
        }
    }
    LogosDialog {
        id: networkSheet
        objectName: "networkSheet"
        title: "Network"
        preferredWidth: 460
        body: ColumnLayout {
            spacing: Theme.spacing.small
            LogosText {
                objectName: "networkSheetNote"
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                color: Theme.palette.textSecondary
                font.pixelSize: Theme.typography.secondaryText
                text: root.networks.length > 0
                      ? "The networks enabled in Ethereum RPC that Uniswap runs on. The choice is this app's own, for this session."
                      : "No network enabled in Ethereum RPC is one Uniswap runs on."
            }
            LogosText {
                visible: root.mainnetChains.length > 0
                text: "Mainnets"
                color: Theme.palette.textSecondary
            }
            Repeater { model: root.mainnetChains; delegate: NetworkChoice {} }
            LogosText {
                visible: root.testnetChains.length > 0
                text: "Testnets"
                color: Theme.palette.textSecondary
            }
            Repeater { model: root.testnetChains; delegate: NetworkChoice {} }
        }
    }

    // ── the Fee and Max slippage sheets, opened from the Swap tab's summary line ────
    // The Fee sheet: Low / Market / Fast as radios with what each tier pays per gas, what the
    // sender priced (the ceiling, each call's gas, the fees, the nonces, the fee basis), and
    // the overrides. Each change re-quotes at once, and the summary line follows it; a fee the
    // sender refused, or an override it would, is said here and nowhere else.
    LogosDialog {
        id: feeSheet
        objectName: "feeSheet"
        title: "Fee"
        preferredWidth: 460
        body: ColumnLayout {
            spacing: Theme.spacing.medium
            SwapFeeTierPicker {
                id: tierGroup
                Layout.fillWidth: true
                custom: advanced.custom
                onPicked: advanced.clear()
                onCustomPicked: advanced.prefill()
                estimates: ({ slow: root.tierEstimate("slow"), normal: root.tierEstimate("normal"),
                              fast: root.tierEstimate("fast") })
            }
            Kit.TxFeeSummary {
                objectName: "swapFeeSummary"
                quote: swapForm.q.fee !== undefined ? swapForm.q.fee : ({})
                tier: swapPage.tier
                calls: swapPage.calls
                nativeSymbol: root.nativeSymbol
                // The kit's "Network fee —" row says nothing until a quote names a ceiling.
                Component.onCompleted: {
                    for (var i = 0; i < children.length; ++i)
                        if (children[i].objectName === "feeRow") {
                            var row = children[i]
                            row.visible = Qt.binding(function () { return row.value !== "—" })
                        }
                }
            }
            SwapFeeOverrides {
                id: advanced
                objectName: "feeOverrides"
                quote: swapForm.q.fee !== undefined ? swapForm.q.fee : ({})
                tierFee: root.fees.tiers !== undefined && root.fees.tiers !== null
                         && root.fees.tiers[swapPage.tier] !== undefined ? root.fees.tiers[swapPage.tier] : null
                calls: swapPage.calls
                callLabels: swapPage.callLabels
            }
        }
        rightActions: [
            LogosButton {
                objectName: "feeSheetDone"
                variant: LogosButton.Variant.Primary
                text: "Done"
                // Custom with a field still empty is not a fee to leave with.
                enabled: !advanced.incomplete
                onClicked: feeSheet.close()
            }
        ]
        // What was on as the sheet opened. Done is off while Custom has an empty field, so a
        // close with one is the X, Esc or a click outside: it puts that back.
        property var openedWith: null
        onOpened: openedWith = advanced.snapshot()
        onClosed: if (advanced.incomplete) advanced.restore(openedWith)
    }
    // The Max slippage sheet: the same settings as the Settings tab, read and written alike.
    LogosDialog {
        id: slippageSheet
        objectName: "slippageSheet"
        title: "Max slippage"
        preferredWidth: 460
        onClosed: sheetPrefs.applyFields()
        body: SwapPrefs {
            id: sheetPrefs
            prefix: "sheet"
            heading: false
        }
        rightActions: [
            LogosButton {
                objectName: "slippageSheetDone"
                variant: LogosButton.Variant.Primary
                text: "Done"
                onClicked: slippageSheet.close()
            }
        ]
    }

    // ── the token picker ─────────────────────────────────────────────────────────
    LogosDialog {
        id: tokenPicker
        objectName: "tokenPicker"
        title: swapPage.picking === "sell" ? "Sell which token?" : "Buy which token?"
        preferredWidth: 460
        onOpened: { pickerSearch.text = ""; root.backend.searchTokens("") }
        body: ColumnLayout {
            spacing: Theme.spacing.small
            LogosSearchBar {
                id: pickerSearch
                objectName: "tokenPickerSearch"
                Layout.fillWidth: true
                placeholderText: "Search by name, symbol or address"
                onTextChanged: pickerDebounce.restart()
                Timer {
                    id: pickerDebounce
                    interval: 250
                    onTriggered: if (root.ready) root.backend.searchTokens(pickerSearch.text.trim())
                }
            }
            LogosText {
                objectName: "tokenPickerNote"
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                textFormat: Text.PlainText
                color: root.catalogueError.length ? Theme.palette.error : Theme.palette.textSecondary
                font.pixelSize: Theme.typography.secondaryText
                text: root.catalogueError.length ? "The token list could not be read: " + root.catalogueError
                    : root.catalogueLoading ? "Searching…"
                    : root.catalogueHasMore ? "Showing " + root.catalogueShown + " of " + root.catalogueTotal
                                              + " matches — scroll for more, or keep typing to narrow."
                    : "Tokens the wallet shows come first, with their balances; the rest are from the "
                      + "token lists the wallet trusts. A token's name proves nothing about it."
            }
            LogosListView {
                objectName: "tokenPickerList"
                Layout.fillWidth: true
                Layout.preferredHeight: 320
                clip: true
                model: pickerModel
                // The next page, asked for once per answer as its end comes into view; the
                // backend ignores the ask while a call is live or once the answer is complete.
                property int askedAt: -1
                onContentYChanged: {
                    if (!root.catalogueHasMore || root.catalogueLoading) return
                    if (contentHeight - contentY - height > 240) return
                    if (askedAt === root.catalogueShown) return
                    askedAt = root.catalogueShown
                    if (root.ready) root.backend.loadMoreCatalogue()
                }
                delegate: LogosItemDelegate {
                    id: pickRow
                    // The ListModel row, read by role: a ListModel delegate has no pickRow.row
                    // on Qt 6.9. The token handed to the form is the original object, found
                    // by key, not this row.
                    readonly property var row: model
                    objectName: "tokenPick_" + row.key
                    width: ListView.view.width
                    // Taller when the name and address wrap on a phone.
                    implicitHeight: Math.max(52, implicitContentHeight + topPadding + bottomPadding)
                    onClicked: {
                        swapPage.selectToken(swapPage.picking, root.tokenByKey(row.key))
                        tokenPicker.close()
                    }
                    contentItem: RowLayout {
                        spacing: Theme.spacing.small
                        TokenGlyph { symbol: pickRow.row.symbol || "" }
                        ColumnLayout {
                            spacing: 0
                            Layout.fillWidth: true
                            RowLayout {
                                spacing: Theme.spacing.tiny
                                LogosText {
                                    textFormat: Text.PlainText
                                    text: pickRow.row.symbol || ""
                                    font.weight: Theme.typography.weightMedium
                                }
                                LogosText {
                                    textFormat: Text.PlainText
                                    text: root.tokenSourceLabel(root.tokenSource(pickRow.row))
                                    color: root.tokenSourceColor(root.tokenSource(pickRow.row))
                                    font.pixelSize: Theme.typography.secondaryText
                                }
                            }
                            // Wrapped, never cut: the address is what tells two tokens of one name apart.
                            LogosText {
                                textFormat: Text.PlainText
                                text: (pickRow.row.name || "") + (pickRow.row.native === true ? "" : "  " + root.shortAddr(pickRow.row.address))
                                color: Theme.palette.textSecondary
                                font.pixelSize: Theme.typography.secondaryText
                                wrapMode: Text.Wrap
                                Layout.fillWidth: true
                            }
                        }
                        LogosText {
                            textFormat: Text.PlainText
                            visible: root.isEnabledToken(pickRow.row)
                            text: root.balanceDisplay(pickRow.row)
                            color: Theme.palette.textSecondary
                        }
                    }
                }
            }
        }
    }

    // ── review, before anything is asked of the sender ───────────────────────────
    Kit.TxReviewDialog {
        id: reviewDialog
        objectName: "reviewDialog"
        title: "Review swap"
        prefix: "review"
        readonly property var sq: swapForm.q
        quote: sq.fee !== undefined ? sq.fee : ({})
        tier: swapPage.tier
        nativeSymbol: root.nativeSymbol
        rows: [
            { name: "reviewPay", label: "You pay", value: (sq.amountInDisplay || "—") + " " + swapPage.sellSymbol },
            { name: "reviewReceive", label: "You receive", value: (sq.amountOutDisplay || "—") + " " + swapPage.buySymbol },
            { name: "reviewMin", label: "At least", value: (sq.amountOutMinDisplay || "—") + " " + swapPage.buySymbol },
            { name: "reviewImpact", label: "Price impact", value: root.impactText(sq.priceImpactBps) }
        ]
        callList: sq.calls !== undefined ? sq.calls : []
        nameOf: root.shortAddr
        // Its own refusal, read as its Confirm is answered; never the live swapError.
        property string shownError: ""
        error: shownError
        onOpened: shownError = ""
        onClosed: shownError = ""
        confirmText: "Confirm swap"
        busy: root.submitting
        confirmEnabled: root.ready && !root.submitting && !root.swapPending
        onConfirmed: {
            shownError = ""
            root.swapSubmitting = true
            root.backend.submitSwap(swapForm.formRequest)
        }
        // While the swap is handed over the backend decides how the review ends: Back, Escape,
        // a press outside and a drag down do nothing.
        closePolicy: root.submitting ? Popup.NoAutoClose : Popup.CloseOnEscape | Popup.CloseOnPressOutside
        onCancelled: if (!root.submitting) close()
    }

    // ── pending approval ─────────────────────────────────────────────────────────
    LogosDialog {
        objectName: "pendingDialog"
        title: "Waiting for approval"
        visible: root.swapPending
        body: ColumnLayout {
            spacing: Theme.spacing.small
            LogosText {
                objectName: "pendingLabel"
                Layout.fillWidth: true
                textFormat: Text.PlainText
                wrapMode: Text.WordWrap
                // Behind the Signer while they decide when Basecamp brought it up; and the
                // only pointer to it when it didn't.
                text: root.approvalNote.length > 0
                      ? root.approvalNote
                      : "Waiting for you to approve this swap in the Signer app."
            }
            // Its line is kept while nothing is being sent, so the sheet doesn't jump as a
            // poll starts and ends.
            LogosText {
                objectName: "pendingPollingNote"
                opacity: root.ready && root.backend.swapPolling ? 1 : 0
                color: Theme.palette.textSecondary
                font.pixelSize: Theme.typography.secondaryText
                text: "Sending…"
            }
            LogosButton {
                objectName: "cancelSwapButton"
                text: "Cancel swap"
                onClicked: root.backend.cancelSwap()
            }
        }
    }

    // ── what the last swap came to ───────────────────────────────────────────────
    LogosDialog {
        objectName: "swapOutcomeDialog"
        title: root.swapOutcome.status === "broadcast" ? "Sent" : "Not sent"
        visible: root.showOutcome
        body: ColumnLayout {
            spacing: Theme.spacing.small
            LogosText {
                objectName: "swapOutcomeLabel"
                Layout.fillWidth: true
                Layout.maximumWidth: 420
                textFormat: Text.PlainText
                wrapMode: Text.WordWrap
                text: {
                    var o = root.swapOutcome
                    if (o.status === "broadcast")
                        return root.outcomeHashes.length > 1
                             ? "Sent to the network: " + root.outcomeHashes.length + " transactions."
                             : "Sent to the network."
                    if (o.status === "rejected")  return "The signer rejected this swap."
                    if (o.status === "cancelled") return "This swap was cancelled."
                    if (o.status === "stuck") return "The broadcast did not answer. The swap may still be on chain; check Activity before trying again."
                    if (o.reason !== undefined && o.reason.length) return o.reason
                    return "This swap did not go out."
                }
            }
            Repeater {
                model: root.outcomeHashes
                RowLayout {
                    objectName: "swapOutcomeHashRow_" + index
                    spacing: Theme.spacing.small
                    LogosSelectableText {
                        text: root.shortHash(modelData)
                        color: Theme.palette.textSecondary
                        font.family: Theme.typography.mono
                    }
                    LogosCopyButton {
                        ToolTip.text: "Copy"
                        ToolTip.visible: hovered
                        ToolTip.delay: 400
                        objectName: "swapOutcomeCopy_" + index
                        value: modelData
                        onCopied: function (v) { root.lastCopiedValue = v }
                    }
                }
            }
            LogosButtonRow {
                Layout.fillWidth: true
                stackOnPhone: false
                leftActions: [
                    LogosButton {
                        objectName: "swapOutcomeDismiss"
                        text: "Done"
                        onClicked: { root.dismissOutcome(); swapPage.clearForm() }
                    }
                ]
                rightActions: [
                    LogosButton {
                        objectName: "swapOutcomeViewActivity"
                        visible: root.swapOutcome.status === "broadcast"
                        text: "View in Activity"
                        onClicked: { root.dismissOutcome(); swapPage.clearForm(); root.selectTab(1) }
                    }
                ]
            }
        }
    }
}
