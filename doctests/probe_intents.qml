// Asking other apps for things, LOADED and DRIVEN, with no app, no backend and no shell.
//
// Three of this view's controls name a CAPABILITY rather than an app; the backend asks
// intents_module for it, and reports each step. What matters here is which ask goes out, that
// the view never asks on Basecamp's QML path, and that each answer lands somewhere sensible —
// including "nobody can do this", which has to leave the user with an instruction. What the
// backend makes of intents_module's replies is doctests/test_intents.cpp's.
import QtQuick

Item {
    id: probe
    width: 900
    height: 700

    readonly property string me: "0x8626f6940E2eb28930eFb4CeF49B2d1F2C9C1199"
    readonly property string handle: "ksh_7f3c9a"
    readonly property string oldSignerText: "Approve this swap in the Signer app to send it."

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
        for (var i = 0; i < kids.length; ++i) { var hit = find(kids[i], name); if (hit) return hit }
        return null
    }
    function node(name) { return find(view.item, name) || ({ text: "<missing>", visible: "<missing>" }) }
    // A LogosDialog is a Popup: its contentItem is not in the tree `find` walks. And never
    // assert a popup's `visible` here — with no window it reads false whatever its binding
    // says. What the view decides is asserted instead.
    function inDialog(dialogName, name) {
        var d = find(view.item, dialogName)
        var hit = (d && d.contentItem) ? find(d.contentItem, name) : null
        return hit || ({ text: "<missing>", visible: "<missing>" })
    }
    function press(name) {
        var b = find(view.item, name)
        if (!b) { probe.failures++; console.log("  FAIL  " + name + " is not in the tree"); return false }
        b.clicked()
        return true
    }

    // The asks the view handed its backend, newest last.
    property var asks: []
    function lastAsk() { return probe.asks.length ? probe.asks[probe.asks.length - 1] : "<none>" }
    function asked(a) { var r = probe.asks; r.push(a); probe.asks = r }
    property int cancels: 0
    // Anything the view tries on Basecamp's QML intent path.
    property int qmlPath: 0

    property var logos: ({
        module: function (n) { return fake }, isViewModuleReady: function (n) { return true },
        request: function () { probe.qmlPath++ }, respond: function () { probe.qmlPath++ }
    })
    function state(o) { return JSON.stringify(o) }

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
        property string tokensJson: "[]"
        property string balancesJson: "[]"
        property string balancesRoute: "direct"
        property string catalogueJson: ""
        property string feeTiersJson: "{}"
        property string quoteJson: "{}"
        property string quoteRequestJson: ""
        property bool quoteStale: false
        property string settingsJson: JSON.stringify({ slippageBps: 50, autoSlippage: true, deadlineMins: 30 })
        property string pendingRequestId: ""
        property string pendingApprovalHandle: ""
        property string lastSwapOutcomeJson: ""
        property string swapsJson: "[]"
        property bool sweepingReceipts: false
        property string handoffJson: "{}"
        property string unlockJson: "{}"
        property string approvalAskJson: "{}"
        function askManageAccounts() { probe.asked("askManageAccounts") }
        function askConfigureTokenLists() { probe.asked("askConfigureTokenLists") }
        function askUnlockWallets(seeds) { probe.asked("askUnlockWallets " + seeds) }
        function refresh() {}
        function selectAccount(a) {}
        function searchTokens(q) {}
        function loadMoreCatalogue() {}
        function quote(r) {}
        function setQuoteAutoRefresh(on) {}
        function setSettings(j) {}
        function submitSwap(r) {}
        function pollSwap() {}
        function cancelSwap() { probe.cancels++; fake.pendingRequestId = ""; fake.pendingApprovalHandle = "" }
        function refreshSwaps() {}
        function refreshPending() {}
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
        interval: 200
        onTriggered: {
            var v = view.item
            console.log("a swap waiting on a human. The backend asks a signer as the handle arrives; the view doesn't")
            fake.pendingRequestId = "snd_1"
            fake.pendingApprovalHandle = probe.handle
            check("nothing went out on the QML path", probe.qmlPath, 0)
            check("...and nothing asked of the backend either", probe.asks.length, 0)
            check("the waiting dialog says so", probe.inDialog("pendingDialog", "pendingLabel").text, "Waiting for you to approve this swap in the Signer app.")

            console.log("")
            console.log("the backend's answers. Success and a refusal by the human say nothing here")
            fake.approvalAskJson = probe.state({ n: 1, handle: probe.handle, state: "asking" })
            fake.approvalAskJson = probe.state({ n: 1, handle: probe.handle, state: "ok" })
            check("success writes no note", v.approvalNote, "")
            fake.approvalAskJson = probe.state({ n: 2, handle: probe.handle, state: "error", error: "unavailable" })
            check("unavailable puts the manual instruction back", v.approvalNote, probe.oldSignerText)
            check("...and the view withdraws nothing itself", probe.cancels, 0)
            check("...the dialog now carries it", probe.inDialog("pendingDialog", "pendingLabel").text, probe.oldSignerText)
            fake.approvalAskJson = probe.state({ n: 3, handle: probe.handle, state: "asking" })
            check("a new ask clears the note", v.approvalNote, "")
            fake.approvalAskJson = probe.state({ n: 3, handle: probe.handle, state: "error", error: "cancelled" })
            check("cancelled is not final (Back, a newer request, Reject): no note", v.approvalNote, "")
            check("...and the dialog keeps waiting", probe.inDialog("pendingDialog", "pendingLabel").text, "Waiting for you to approve this swap in the Signer app.")
            fake.approvalAskJson = probe.state({ n: 4, handle: probe.handle, state: "error", error: "timeout" })
            check("timeout (the Signer showed it): it is still approved there", v.approvalNote, probe.oldSignerText)
            fake.approvalAskJson = probe.state({ n: 5, handle: probe.handle, state: "error", error: "failed" })
            check("failed (intents_module lost it): the same", v.approvalNote, probe.oldSignerText)
            fake.approvalAskJson = probe.state({ n: 6, handle: probe.handle, state: "error", error: "bad_request" })
            check("bad_request: no signer shows it, and the note says why", v.approvalNote, "Could not reach a signer (bad_request).")
            check("...and the view still withdraws nothing: the backend does", probe.cancels, 0)

            console.log("")
            console.log("an answer about a swap that is no longer the pending one moves nothing")
            fake.pendingApprovalHandle = ""; fake.pendingRequestId = "snd_5"; fake.pendingApprovalHandle = probe.handle
            check("a new swap's handle clears the note", v.approvalNote, "")
            fake.approvalAskJson = probe.state({ n: 5, handle: "ksh_earlier", state: "error", error: "timeout" })
            check("a late timeout for the earlier swap writes nothing", v.approvalNote, "")
            fake.pendingApprovalHandle = ""; fake.pendingRequestId = ""

            console.log("")
            console.log("the hand-offs: Accounts and Token lists name a capability, and nobody may hold it")
            press("manageAccountsButton")
            check("Accounts asks the backend for the accounts intent", probe.lastAsk(), "askManageAccounts")
            fake.handoffJson = probe.state({ n: 1, intent: "evm.accounts.manage", state: "error", error: "unavailable" })
            check("...and says so when nobody offers it", v.intentNote, "No app on this device manages accounts.")
            v.selectTab(2)
            press("tokenListsEntry")
            check("Token lists asks for the token-lists intent", probe.lastAsk(), "askConfigureTokenLists")
            check("...clearing the last note at once", v.intentNote, "")
            fake.handoffJson = probe.state({ n: 2, intent: "evm.token_lists.configure", state: "error", error: "unavailable" })
            check("...with its own instruction", v.intentNote, "No app on this device manages token lists.")
            fake.handoffJson = probe.state({ n: 3, intent: "evm.token_lists.configure", state: "error", error: "failed" })
            check("another refusal is said as it came", v.intentNote, "That request did not go through (failed).")
            fake.handoffJson = probe.state({ n: 4, intent: "evm.token_lists.configure", state: "asking" })
            fake.handoffJson = probe.state({ n: 4, intent: "evm.token_lists.configure", state: "ok" })
            check("a hand-off that went through leaves no note", v.intentNote, "")

            console.log("")
            console.log("unlocking: the seeds go to the backend, and a refusal is said in words")
            v.unlockWallets(["s1", "s2"])
            check("Unlock asks the backend, with the locked wallets' seeds", probe.lastAsk(), 'askUnlockWallets {"seeds":["s1","s2"]}')
            fake.unlockJson = probe.state({ n: 1, state: "error", error: "unavailable" })
            check("...and says so when nobody unlocks wallets", v.unlockNote, "No app on this device unlocks wallets.")
            fake.unlockJson = probe.state({ n: 2, state: "asking" })
            check("a new unlock clears it", v.unlockNote, "")
            fake.unlockJson = probe.state({ n: 2, state: "error", error: "bad_request" })
            check("...another refusal asks to try again", v.unlockNote, "The wallet was not unlocked. Try again.")
            fake.unlockJson = probe.state({ n: 3, state: "asking" })
            fake.unlockJson = probe.state({ n: 3, state: "error", error: "cancelled" })
            check("cancelled says nothing", v.unlockNote, "")
            // The Signer may have unlocked it all the same: the outcome isn't known.
            for (var k = 0, codes = ["timeout", "failed"]; k < codes.length; ++k) {
                fake.unlockJson = probe.state({ n: 4 + k, state: "asking" })
                fake.unlockJson = probe.state({ n: 4 + k, state: "error", error: codes[k] })
                check(codes[k] + " says it isn't known, and where to look", v.unlockNote,
                      "It isn't known whether the wallet was unlocked. Check the Signer app before trying again.")
            }
            check("and nothing at all went out on the QML path", probe.qmlPath, 0)

            console.log("")
            console.log("the outcome dialog, when the swap settles")
            fake.pendingRequestId = ""
            fake.lastSwapOutcomeJson = JSON.stringify({ status: "broadcast", hashes: ["0xa0", "0xa1"] })
            check("it is shown", v.showOutcome, true)
            check("...counting the transactions", probe.inDialog("swapOutcomeDialog", "swapOutcomeLabel").text, "Sent to the network: 2 transactions.")
            v.dismissOutcome()
            check("dismissed, it stays down", v.showOutcome, false)
            fake.lastSwapOutcomeJson = JSON.stringify({ status: "rejected" })
            check("a rejection is a new outcome", probe.inDialog("swapOutcomeDialog", "swapOutcomeLabel").text, "The signer rejected this swap.")
            fake.lastSwapOutcomeJson = JSON.stringify({ status: "stuck", reason: "the broadcast has not answered" })
            check("stuck says the swap may be on chain", String(probe.inDialog("swapOutcomeDialog", "swapOutcomeLabel").text).indexOf("may still be on chain") > 0, true)

            console.log("")
            console.log("RESULT: " + (probe.failures ? probe.failures + " FAILED" : "ALL PASS"))
            Qt.exit(probe.failures ? 1 : 0)
        }
    }
}
