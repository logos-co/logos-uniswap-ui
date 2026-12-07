// Once the app closes, the backend starts nothing new: the polls stop, and no event, retry,
// reply's continuation or slot calls uniswap_backend or asks intents_module, even after a
// Synchronous unload. The asks still open are withdrawn, and the unload waits for that.
//
// A swap nothing will follow once the app is gone (the one waiting on a signer, one a submit on
// its way makes, one made after its submit was given up on) is read first and withdrawn only if
// that read says it still awaits approval; anything else is logged as unresolved. The unload
// waits for all of it, up to its own deadline, and calls unloadFinished() once.

#include "uniswap_ui_backend.h"
#include "logos_sdk.h"

#include <QtTest>

#include <memory>

namespace {
const QString kQuote = QStringLiteral(R"({"tokenIn":"0xa","tokenOut":"0xb","amountUnits":"1"})");
const QString kAwaiting = QStringLiteral(R"({"ok":true,"status":"awaitingApproval","final":false})");
const QString kCancelled = QStringLiteral(R"({"ok":true,"status":"cancelled","final":true})");
const QString kStatus = QStringLiteral("uniswap_backend.swap_status");
const QString kCancelAsync = QStringLiteral("uniswap_backend.cancel_swap_async");
const QString kCancelSync = QStringLiteral("uniswap_backend.cancel_swap");
QString made(const QString &id)
{
    return QStringLiteral(R"({"ok":true,"pending":true,"requestId":"%1","handle":"h-%1"})").arg(id);
}

// What the backend logs, as "W <message>" / "I <message>", passed on to QtTest's own handler.
QStringList g_log;
QtMessageHandler g_testHandler = nullptr;
void captureLog(QtMsgType type, const QMessageLogContext &ctx, const QString &msg)
{
    g_log << QStringLiteral("%1 %2").arg(type == QtWarningMsg ? QStringLiteral("W")
                                         : type == QtInfoMsg  ? QStringLiteral("I")
                                                              : QStringLiteral("D"), msg);
    if (g_testHandler)
        g_testHandler(type, ctx, msg);
}
bool logged(const QString &type, const QString &needle)
{
    for (const QString &line : g_log)
        if (line.startsWith(type + QLatin1Char(' ')) && line.contains(needle))
            return true;
    return false;
}
}

class UnloadTest : public QObject {
    Q_OBJECT

    std::unique_ptr<LogosModules> m_modules;
    std::unique_ptr<UniswapUiBackend> m_backend;
    int m_finished = 0;

    Calls& calls() { return m_modules->calls; }

    void startBackend() {
        m_backend = std::make_unique<UniswapUiBackend>();
        m_backend->_logosCoreSetLogosModulesPtr_(m_modules.get());
        m_backend->_logosCoreSetContext_({}, {}, {});
    }

    LogosShutdown unload() {
        m_backend->_logosCoreSetUnloadFinished_([this] { ++m_finished; });
        return m_backend->_logosCoreAboutToUnload_();
    }

    // A swap waiting on a signer, its signer asked through intents_module (handle "ask-1").
    void pendingSwap(const QString &id) {
        startBackend();
        m_backend->submitSwap(kQuote);
        calls().answer(QStringLiteral("uniswap_backend.swap"), made(id));
        QCOMPARE(m_backend->pendingRequestId(), id);
        calls().answer(QStringLiteral("intents_module.request"),
                       QStringLiteral(R"({"ok":true,"handle":"ask-1","receipt":"r-1"})"));
    }

private slots:
    void initTestCase() { g_testHandler = qInstallMessageHandler(captureLog); }
    void cleanupTestCase() { qInstallMessageHandler(g_testHandler); }

    void init() {
        m_finished = 0;
        m_modules = std::make_unique<LogosModules>();
        g_log.clear();
    }

    void cleanup() {
        m_backend.reset();
        m_modules.reset();
    }

    // The networks couldn't be read: they are asked again after 5 s, but not once the app closes.
    void aNetworkRetryAfterUnloadReadsNothing() {
        m_modules->uniswap_backend.networksReply = QStringLiteral(R"({"ok":false,"error":"down"})");
        startBackend();
        QVERIFY(unload() == LogosShutdown::Synchronous);
        const QStringList before = calls().names;
        QTest::qWait(5500);
        QCOMPARE(calls().names, before);
    }

    // The quote is priced again every 12 s, but not once the app closes.
    void theQuotePollStopsAtUnload() {
        startBackend();
        m_backend->quote(kQuote);
        calls().answer(QStringLiteral("uniswap_backend.quote"), QStringLiteral(R"({"ok":false})"));
        m_backend->setQuoteAutoRefresh(true);
        unload();
        const QStringList before = calls().names;
        QTest::qWait(12500);
        QCOMPARE(calls().names, before);
    }

    // An event that comes as the app closes reads nothing.
    void anEventAfterUnloadReadsNothing() {
        startBackend();
        unload();
        const QStringList before = calls().names;
        UniswapBackend& b = m_modules->uniswap_backend;
        b.networksChanged(1);
        b.accountsChanged(1);
        b.tokensChanged(1);
        b.swapsChanged(QString());
        b.swapStatusChanged(QString());
        QTest::qWait(100);
        QCOMPARE(calls().names, before);
    }

    // The balances answer as the app closes: the swaps aren't read after them.
    void aBalancesReplyAfterUnloadReadsNoSwaps() {
        startBackend();
        QVERIFY(calls().names.contains(QStringLiteral("uniswap_backend.balances")));
        unload();
        const QStringList before = calls().names;
        calls().answer(QStringLiteral("uniswap_backend.balances"), QStringLiteral(R"({"ok":true,"balances":[]})"));
        QTest::qWait(100);
        QCOMPARE(calls().names, before);
    }

    // After the unload no slot calls a module, nor asks another app, even once the unload is done.
    void noSlotCallsAModuleAfterTheUnload() {
        startBackend();
        QVERIFY(unload() == LogosShutdown::Synchronous);
        const QStringList before = calls().names;
        m_backend->refresh();
        m_backend->selectAccount(QStringLiteral("0xdef"));
        m_backend->selectNetwork(10);
        m_backend->searchTokens(QStringLiteral("usdc"));
        m_backend->loadMoreCatalogue();
        m_backend->quote(kQuote);
        m_backend->setQuoteAutoRefresh(true);
        m_backend->submitSwap(kQuote);
        m_backend->cancelSwap();
        m_backend->refreshSwaps();
        m_backend->askManageAccounts();
        m_backend->askConfigureTokenLists();
        m_backend->askUnlockWallets(QStringLiteral("{}"));
        QTest::qWait(2000);
        QCOMPARE(calls().names, before);
        QCOMPARE(m_finished, 0);
    }

    // An ask open at unload is withdrawn, and the unload waits for the withdrawal: once.
    void anOpenAskIsWithdrawnAndWaitedFor() {
        startBackend();
        m_backend->askManageAccounts();
        calls().answer(QStringLiteral("intents_module.request"),
                       QStringLiteral(R"({"ok":true,"handle":"h-1","receipt":"r-1"})"));
        QVERIFY(unload() == LogosShutdown::Asynchronous);
        QCOMPARE(calls().names.count(QStringLiteral("intents_module.cancel")), 1);
        QCOMPARE(m_finished, 0);
        calls().answer(QStringLiteral("intents_module.cancel"), QStringLiteral(R"({"ok":true})"));
        QCOMPARE(m_finished, 1);
        m_backend->askManageAccounts();
        QTest::qWait(100);
        QCOMPARE(calls().names.count(QStringLiteral("intents_module.request")), 1);
        QCOMPARE(m_finished, 1);
    }

    // ---- a swap nothing will follow: status first, withdrawn only while awaiting approval ----

    // The swap waiting on a signer at unload is read, and withdrawn as it still awaits approval.
    // It used to be left as it was, with no read and no withdrawal.
    void aSwapAwaitingApprovalIsReadThenWithdrawn() {
        pendingSwap(QStringLiteral("s1"));
        QVERIFY(unload() == LogosShutdown::Asynchronous);
        QCOMPARE(calls().names.count(kStatus), 1);
        QCOMPARE(calls().names.count(kCancelAsync), 0);
        calls().answer(kStatus, kAwaiting);
        QCOMPARE(calls().names.count(kCancelAsync), 1);
        QVERIFY(calls().names.indexOf(kStatus) < calls().names.indexOf(kCancelAsync));
        calls().answer(QStringLiteral("intents_module.cancel"), QStringLiteral(R"({"ok":true})"));
        QCOMPARE(m_finished, 0);
        calls().answer(kCancelAsync, kCancelled);
        QCOMPARE(m_finished, 1);
        QCOMPARE(calls().names.count(kCancelSync), 0);
        QVERIFY(logged("I", "swap s1 (waiting on a signer) is withdrawn"));
        QVERIFY(!logged("W", "s1"));
    }

    // Approved meanwhile, or anything else that read can say: no withdrawal, and the swap is
    // logged as unresolved, never as withdrawn. The read itself is what broadcasts an approved one.
    void aSwapNotAwaitingApprovalIsLeftUnresolved_data() {
        QTest::addColumn<QString>("reply");
        QTest::addColumn<QString>("reason");
        QTest::newRow("broadcasting") << R"({"ok":true,"status":"broadcasting","final":false})" << "status broadcasting";
        QTest::newRow("broadcast") << R"({"ok":true,"status":"broadcast","hash":"0xh","final":true})" << "status broadcast";
        QTest::newRow("stuck") << R"({"ok":true,"status":"stuck","final":true})" << "status stuck";
        QTest::newRow("failed") << R"({"ok":true,"status":"failed","reason":"leg 1","final":true})" << "status failed";
        QTest::newRow("held by the gate") << R"({"ok":true,"status":"awaitingApproval","blocked":true,"reason":"proxy down","final":false})"
                                          << "approved, and held by the sender";
        QTest::newRow("held, locked") << R"({"ok":true,"status":"awaitingApproval","locked":true,"final":false})"
                                      << "approved, and held by the sender";
        QTest::newRow("refused") << R"({"ok":false,"error":"no time left to read the approval","final":false})"
                                 << "its status read was refused";
        QTest::newRow("no reply") << QString() << "its status read got no reply";
    }
    void aSwapNotAwaitingApprovalIsLeftUnresolved() {
        QFETCH(QString, reply);
        QFETCH(QString, reason);
        pendingSwap(QStringLiteral("s2"));
        QVERIFY(unload() == LogosShutdown::Asynchronous);
        calls().answer(QStringLiteral("intents_module.cancel"), QStringLiteral(R"({"ok":true})"));
        QCOMPARE(calls().names.count(kStatus), 1);
        if (reply.isEmpty())
            calls().fail(kStatus);
        else
            calls().answer(kStatus, reply);
        QCOMPARE(m_finished, 1);
        QCOMPARE(calls().names.count(kCancelAsync), 0);
        QCOMPARE(calls().names.count(kCancelSync), 0);
        QVERIFY(logged("W", "swap s2 (waiting on a signer) is unresolved at close: " + reason));
        QVERIFY(!logged("I", "is withdrawn"));
    }

    // A swap the read finds already ended with nothing sent needs nothing more.
    void aSwapAlreadyRejectedNeedsNothing() {
        pendingSwap(QStringLiteral("s9"));
        QVERIFY(unload() == LogosShutdown::Asynchronous);
        calls().answer(QStringLiteral("intents_module.cancel"), QStringLiteral(R"({"ok":true})"));
        calls().answer(kStatus, QStringLiteral(R"({"ok":true,"status":"rejected","final":true})"));
        QCOMPARE(m_finished, 1);
        QCOMPARE(calls().names.count(kCancelAsync), 0);
        QVERIFY(logged("I", "swap s9 (waiting on a signer) had already ended: rejected"));
        QVERIFY(!logged("W", "s9"));
    }

    // Read as awaiting approval, but the withdrawal is refused (its broadcast was claimed in
    // between): unresolved, not cleaned up.
    void aRefusedWithdrawalIsUnresolved() {
        pendingSwap(QStringLiteral("s3"));
        QVERIFY(unload() == LogosShutdown::Asynchronous);
        calls().answer(QStringLiteral("intents_module.cancel"), QStringLiteral(R"({"ok":true})"));
        calls().answer(kStatus, kAwaiting);
        calls().answer(kCancelAsync, QStringLiteral(R"({"ok":false,"error":"this send is being broadcast and can no longer be cancelled"})"));
        QCOMPARE(m_finished, 1);
        QVERIFY(logged("W", "swap s3 (waiting on a signer) is unresolved at close: its withdrawal was refused"));
        QVERIFY(!logged("I", "is withdrawn"));
    }

    // A submit on its way at unload: the unload waits for its reply, and closes the swap it made,
    // asking no signer. It used to return Synchronous with the submit still out.
    void anInFlightSubmitIsWaitedForAndItsSwapClosed() {
        startBackend();
        m_backend->submitSwap(kQuote);
        QVERIFY(unload() == LogosShutdown::Asynchronous);
        QCOMPARE(m_finished, 0);
        calls().answer(QStringLiteral("uniswap_backend.swap"), made(QStringLiteral("s4")));
        QCOMPARE(m_finished, 0);
        QCOMPARE(calls().names.count(kStatus), 1);
        calls().answer(kStatus, kAwaiting);
        calls().answer(kCancelAsync, kCancelled);
        QCOMPARE(m_finished, 1);
        QCOMPARE(calls().names.count(QStringLiteral("intents_module.request")), 0);
        QVERIFY(logged("I", "swap s4 (made by a submit answered as the app closed) is withdrawn"));
    }

    // ...and one the backend refused made nothing, so nothing more is called.
    void aRefusedSubmitAtUnloadNeedsNothing() {
        startBackend();
        m_backend->submitSwap(kQuote);
        QVERIFY(unload() == LogosShutdown::Asynchronous);
        calls().answer(QStringLiteral("uniswap_backend.swap"), QStringLiteral(R"({"ok":false,"error":"no route"})"));
        QCOMPARE(m_finished, 1);
        QCOMPARE(calls().names.count(kStatus), 0);
    }

    // No reply to the submit by the deadline: the unload ends anyway, once, with the submit logged
    // as unresolved. Its reply, coming after, starts nothing.
    void aSubmitUnansweredByTheDeadlineIsUnresolved() {
        startBackend();
        m_backend->submitSwap(kQuote);
        QVERIFY(unload() == LogosShutdown::Asynchronous);
        QTest::qWait(7000);
        QCOMPARE(m_finished, 0);
        QTRY_COMPARE_WITH_TIMEOUT(m_finished, 1, 2000);
        QVERIFY(logged("W", "submit(s) unresolved at close"));
        QVERIFY(logged("W", "outcome not known at close"));
        const QStringList before = calls().names;
        calls().answer(QStringLiteral("uniswap_backend.swap"), made(QStringLiteral("s5")));
        QTest::qWait(100);
        QCOMPARE(calls().names, before);
        QCOMPARE(m_finished, 1);
        QVERIFY(logged("W", "swap s5 (made by a submit answered as the app closed) is unresolved at close"));
    }

    // The deadline ends the unload whatever is still out, once, and every call the unload makes
    // is budgeted from the time it has left. A reply after the deadline starts nothing.
    void theDeadlineEndsTheUnloadOnce() {
        pendingSwap(QStringLiteral("s6"));
        QVERIFY(unload() == LogosShutdown::Asynchronous);
        QCOMPARE(calls().timeouts.value(kStatus).size(), 1);
        QVERIFY(calls().timeouts.value(kStatus).last() > 7000);
        QVERIFY(calls().timeouts.value(kStatus).last() <= 8000);
        QVERIFY(calls().timeouts.value(QStringLiteral("intents_module.cancel")).last() <= 8000);
        QTest::qWait(7000);
        QCOMPARE(m_finished, 0);
        QTRY_COMPARE_WITH_TIMEOUT(m_finished, 1, 2000);
        QVERIFY(logged("W", "swap s6 (waiting on a signer) is unresolved at close: its status read got no reply by the unload's deadline"));
        const QStringList before = calls().names;
        calls().answer(kStatus, kAwaiting);
        calls().answer(QStringLiteral("intents_module.cancel"), QStringLiteral(R"({"ok":true})"));
        QTest::qWait(100);
        QCOMPARE(calls().names, before);
        QCOMPARE(m_finished, 1);
    }

    // A withdrawal still to make when the deadline comes is not made.
    void aWithdrawalLeftAtTheDeadlineIsNotMade() {
        pendingSwap(QStringLiteral("s8"));
        QVERIFY(unload() == LogosShutdown::Asynchronous);
        calls().answer(QStringLiteral("intents_module.cancel"), QStringLiteral(R"({"ok":true})"));
        calls().answer(kStatus, kAwaiting);
        QCOMPARE(calls().names.count(kCancelAsync), 1);
        QVERIFY(calls().timeouts.value(kCancelAsync).last() <= 8000);
        QTRY_COMPARE_WITH_TIMEOUT(m_finished, 1, 9000);
        QVERIFY(logged("W", "swap s8 (waiting on a signer) is unresolved at close: its withdrawal got no reply by the unload's deadline"));
        calls().answer(kCancelAsync, kCancelled);
        QCOMPARE(m_finished, 1);
        QVERIFY(!logged("I", "is withdrawn"));
    }

    // ---- intents_module restarting ----

    // A restart during an unlock may follow the Signer unlocking the wallets: they are read again.
    // The unlock's state used to be published with no read.
    void aRestartDuringAnUnlockReadsTheAccounts() {
        startBackend();
        m_backend->askUnlockWallets(QStringLiteral("{}"));
        calls().answer(QStringLiteral("intents_module.request"),
                       QStringLiteral(R"({"ok":true,"handle":"u-1","receipt":"r-1"})"));
        QTest::qWait(200);  // the start's own second refresh, once it has adopted the chain
        const int reads = calls().names.count(QStringLiteral("uniswap_backend.accounts"));
        QVERIFY(calls().subscription);
        calls().subscription(logos::SubStatus::Armed, 2);
        QTRY_COMPARE_WITH_TIMEOUT(calls().names.count(QStringLiteral("uniswap_backend.accounts")), reads + 1, 2000);
        QVERIFY(m_backend->unlockJson().contains(QStringLiteral("\"failed\"")));
    }

    // ---- a swap made after its submit was given up on (withdrawLateSwap) ----

    // Read before it is withdrawn, and only withdrawn while it awaits approval. It used to be
    // withdrawn unread, by a synchronous cancel_swap queued on the event loop.
    void aLateSwapIsReadBeforeItIsWithdrawn() {
        startBackend();
        m_backend->withdrawLateSwap(QStringLiteral("late-1"));
        QTest::qWait(50);
        QCOMPARE(calls().names.count(kCancelSync), 0);
        QCOMPARE(calls().names.count(kStatus), 1);
        QCOMPARE(calls().timeouts.value(kStatus).last(), kCallBudgetMs);
        calls().answer(kStatus, kAwaiting);
        QCOMPARE(calls().names.count(kCancelAsync), 1);
        calls().answer(kCancelAsync, kCancelled);
        QVERIFY(logged("I", "swap late-1 (made after its submit was given up on) is withdrawn"));
    }

    // ...and one the person approved meanwhile is left to its broadcast.
    void anApprovedLateSwapIsNotWithdrawn() {
        startBackend();
        m_backend->withdrawLateSwap(QStringLiteral("late-2"));
        calls().answer(kStatus, QStringLiteral(R"({"ok":true,"status":"broadcasting","final":false})"));
        QTest::qWait(50);
        QCOMPARE(calls().names.count(kCancelAsync), 0);
        QCOMPARE(calls().names.count(kCancelSync), 0);
        QVERIFY(logged("W", "swap late-2 (made after its submit was given up on) is unresolved: status broadcasting"));
    }

    // Its closing is counted in the unload's wait, whether it began before the unload or during
    // it. A withdrawal queued just before the unload used to run after it, unread and uncounted.
    void aLateSwapIsCountedInTheUnload() {
        startBackend();
        m_backend->withdrawLateSwap(QStringLiteral("late-3"));
        QVERIFY(unload() == LogosShutdown::Asynchronous);
        QTest::qWait(50);
        QCOMPARE(calls().names.count(kCancelSync), 0);
        QCOMPARE(m_finished, 0);
        calls().answer(kStatus, kAwaiting);
        QCOMPARE(calls().names.count(kCancelAsync), 1);
        QVERIFY(calls().timeouts.value(kCancelAsync).last() <= 8000);
        QCOMPARE(m_finished, 0);
        calls().answer(kCancelAsync, kCancelled);
        QCOMPARE(m_finished, 1);
        QVERIFY(logged("I", "swap late-3 (made after its submit was given up on) is withdrawn"));
    }

    // Once the unload is done, nothing of it starts: it is logged as unresolved.
    void aLateSwapAfterTheUnloadStartsNothing() {
        startBackend();
        QVERIFY(unload() == LogosShutdown::Synchronous);
        const QStringList before = calls().names;
        m_backend->withdrawLateSwap(QStringLiteral("late-4"));
        QTest::qWait(100);
        QCOMPARE(calls().names, before);
        QCOMPARE(m_finished, 0);
        QVERIFY(logged("W", "swap late-4 (made after its submit was given up on) is unresolved at close"));
    }
};

QTEST_GUILESS_MAIN(UnloadTest)
#include "unload_test.moc"
