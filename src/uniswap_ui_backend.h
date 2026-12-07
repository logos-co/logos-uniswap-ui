#pragma once

#include <functional>

#include <QDeadlineTimer>
#include <QHash>
#include <QJsonObject>
#include <QObject>
#include <QString>
#include <QTimer>

#include "uniswap_ui_apply.h"
#include "uniswap_ui_guard.h"
#include "uniswap_ui_intents.h"
#include "uniswap_ui_scope.h"
#include "rep_uniswap_ui_source.h"
#include "logos_module_context.h"

// The Uniswap app's backend.
//
// Every module call is made here, to uniswap_backend alone; the QML half renders and makes no
// module calls of its own. Nothing on this class takes or returns key material: the backend
// quotes, builds and hands the swap to the sender, and composes the chain, token, account and
// fee reads. It never broadcasts: the sender does, once the keystore has a human's yes.
//
// It holds no rule about what may reach the screen. Every scoped value is produced by a pure
// transition in uniswap_ui_apply.h and published through publishScope() below, so the guard
// deciding whether a reply is rendered is executed by doctests/test_apply.cpp rather than
// described by a grep over this file.
class UniswapUiBackend : public UniswapUiSimpleSource,
                         public LogosModuleContext
{
public:
    UniswapUiBackend();

    void refresh() override;
    void selectAccount(QString address) override;
    void selectNetwork(int chainId) override;
    void searchTokens(QString query) override;
    void loadMoreCatalogue() override;
    void quote(QString requestJson) override;
    void setQuoteAutoRefresh(bool on) override;
    void setSettings(QString settingsJson) override;
    void submitSwap(QString requestJson) override;
    void pollSwap() override;
    void cancelSwap() override;
    void refreshSwaps() override;
    void refreshPending() override;
    void askManageAccounts() override;
    void askConfigureTokenLists() override;
    void askUnlockWallets(QString paramsJson) override;

    /// The two halves of the selection, overridden onto publishSelection() below, so a
    /// handler that publishes an account or a network gets the withdrawal whether it asked
    /// for it or not.
    void setSelectedAccount(QString address) override;
    void setActiveNetworkJson(QString networkJson) override;

protected:
    void onContextReady() override;
    /// The app is closing: its asks still open are withdrawn first.
    LogosShutdown aboutToUnload() override;

private:
    // tests/backend reaches withdrawLateSwap() directly: a submit is given up on only once its
    // claim lapses with no callback, which a fake can't make happen on time.
    friend class UnloadTest;

    void publishSelection(const QString &account, const QString &networkJson);
    ScopedState scopeSnapshot() const;
    /// The ONLY writer of a scoped property.
    void publishScope(const ScopedState &s);
    Selection shown() const;
    bool selectionHeld(quint64 gen) const { return gen == m_dataGen; }
    bool adoptChain(int chainId);

    bool beginLane(AsyncLane &lane, quint64 *slot);
    void handOnLane(AsyncLane &lane);
    bool beginClaim(InFlight &claim, quint64 *slot, const SetLoading &setLoading,
                    int budgetMs = kOneCallBudgetMs);

    void loadNetwork();
    void loadAccounts();
    /// Balances then this app's swaps, asynchronously: both reach eth_rpc's verified gate.
    void loadBalancesAndSwaps();
    void loadFeeTiers();
    /// One quote, one call: the backend builds the swap and has the sender price it. On one
    /// lane, so a keystroke landing mid-call is priced after it, never beside it.
    void runQuote(const QString &requestJson, bool interactive);
    void runCatalogueSearch();
    void applyVerifiedProxy(const QString &verdictJson);
    void pollVerifiedProxy();
    void refreshVerifiedProxy();
    void setSweep(bool due);
    /// Surface a refusal verbatim on this app's own error line.
    bool failed(const QString &reply, const QString &context);
    void refreshSoon();
    void surfaceSwapError(const QString &error);
    /// A swap the backend made for a submit whose answer was given up on, after a newer submit
    /// took over: nothing follows it, so it is closed (closeSwap).
    void withdrawLateSwap(const QString &requestId);
    /// A swap nothing will follow. Its status is read first: a person may have approved it, and
    /// that read broadcasts it. It is withdrawn only if the read says it still awaits approval.
    /// Anything else is logged as unresolved. `why` names it in the log.
    void closeSwap(const QString &requestId, const QString &why);
    void closeSwapRead(const QString &requestId, const QString &reply);
    void closeSwapWithdrawn(const QString &requestId, const QString &reply);
    void swapUnresolved(const QString &requestId, const QString &why, const QString &reason) const;
    /// A swap() reply that came while the app closes: the swap it made, if any, is closed.
    void submitAnsweredAtUnload(bool callOk, const QString &reply, const QString &callError);
    /// A call's budget: the unload's time left while the app closes, else `budgetMs`.
    int timeLeftMs(int budgetMs) const;
    /// The unload's deadline: what is still out is logged, and the unload ends.
    void unloadDeadlineReached();

    using Publish = std::function<void(const QJsonObject &state)>;
    // Ask intents_module for `intent` as `ask`'s newest request, publishing each step; a
    // request it replaces is withdrawn. The answer comes as `settled` fires (onContextReady).
    void askThrough(IntentAsk &ask, const QString &intent, const QJsonObject &params,
                    const QJsonObject &opened, const Publish &publish);
    void fetchIntentResult(IntentAsk &ask, const QString &handle, const Publish &publish);
    /// Withdraw `open`, if it is a request.
    void withdraw(const IntentAsk::Open &open);
    /// The app closing: it is done once no request() reply or withdrawal is awaited.
    void finishUnload();
    /// The unlock ask's state, published; the wallets are read again when it may have unlocked them.
    void publishUnlock(const QJsonObject &state);
    // The swap waiting on a human, and the signer asked to look at it: every change of the
    // approval handle goes through here.
    void setApprovalHandle(const QString &handle);
    void publishApprovalAsk(const QJsonObject &state);
    // intents_module started over: the requests it held went with it.
    void intentsRestarted();

    bool m_inFlight = false;
    bool m_networkRetry = false;
    bool m_refreshAgain = false;
    QTimer m_sendPoll;
    QTimer m_pendingPoll;
    QTimer m_vpPoll;
    QTimer m_quotePoll;
    InFlight m_vpInFlight;
    int m_vpSilent = 0;

    AsyncLane m_dataLane;
    AsyncLane m_quoteLane;
    AsyncLane m_catalogueLane;
    InFlight m_feesInFlight;
    /// One poll of the swap awaiting approval at a time: `send_status` IS the broadcast.
    InFlight m_pollInFlight;
    /// One submit at a time, guarded here and not by the view's button: the view's copy of
    /// what is pending lags. The claim's ticket says which submit a reply answers.
    InFlight m_submitInFlight;
    /// A submit whose answer is still awaited. Cleared by the answer or, with the outcome not
    /// known, by the claim lapsing.
    bool m_submitting = false;
    bool m_quoteAgainInteractive = false;
    QString m_quoteRequest;
    QString m_catalogueQuery;
    int m_catalogueChain = 0;
    /// The first row the next call asks for: 0 for a new question, the rows held for its next page.
    int m_catalogueOffset = 0;
    QJsonObject m_settings;
    quint64 m_dataGen = 0;
    quint64 m_quoteGen = 0;

    /// request() calls whose reply hasn't come, and withdrawals sent while closing, not answered yet.
    int m_requesting = 0;
    int m_withdrawing = 0;
    /// swap() calls whose reply hasn't come: each may have made a swap.
    int m_submitsOut = 0;
    /// closeSwap()'s status reads and withdrawals not answered yet, and the swaps they are for.
    int m_closingCalls = 0;
    struct Closing {
        QString why;   ///< what the swap is, for the log
        QString step;  ///< what it waits for
    };
    QHash<QString, Closing> m_closingSwaps;
    bool m_unloading = false;    ///< aboutToUnload() ran: nothing new starts, and it stays so
    bool m_unloadWaits = false;  ///< it returned Asynchronous and unloadFinished() hasn't run
    bool m_unloadDone = false;   ///< unloadFinished() ran, or Synchronous was returned: no call starts
    QDeadlineTimer m_unloadDeadline;

    IntentAsk m_handoffAsk;
    IntentAsk m_unlockAsk;
    IntentAsk m_approvalAsk;
};
