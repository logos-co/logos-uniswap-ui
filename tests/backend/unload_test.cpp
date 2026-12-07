// Once the app closes, the backend starts nothing new: the polls stop, and no event, retry,
// reply's continuation or slot calls uniswap_backend or asks intents_module, even after a
// Synchronous unload. The asks still open are withdrawn, and the unload waits for that.

#include "uniswap_ui_backend.h"
#include "logos_sdk.h"

#include <QtTest>

#include <memory>

namespace {
const QString kQuote = QStringLiteral(R"({"tokenIn":"0xa","tokenOut":"0xb","amountUnits":"1"})");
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

private slots:
    void init() {
        m_finished = 0;
        m_modules = std::make_unique<LogosModules>();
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
};

QTEST_GUILESS_MAIN(UnloadTest)
#include "unload_test.moc"
