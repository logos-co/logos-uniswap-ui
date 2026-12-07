#include "uniswap_ui_backend.h"

#include <QDateTime>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>

// The generated umbrella carrying `struct LogosModules` — without it `modules()` is an
// incomplete type and every dependency call fails to compile.
#include "logos_sdk.h"

namespace {

constexpr int kSendPollMs = 1500;
constexpr int kPendingPollMs = 5000;
constexpr int kVerifiedPollMs = 5000;
constexpr int kMaxSilentPolls = 3;
const QString kIntentsModule = QStringLiteral("intents_module");
constexpr int kIntentCallMs = 10000;
// A result() read that got no reply is made again after this.
constexpr int kResultRetryMs = 1000;
// The host waits 10 s for unloadFinished() after an Asynchronous aboutToUnload(), then tears
// the module down anyway (logos-module-loader-qt's logos_host, kUnloadGraceMs), inside the
// subprocess container's 12 s before SIGKILL. The unload ends by this deadline, whatever is
// still out, and every call it makes is budgeted from the time left.
constexpr int kUnloadDeadlineMs = 8000;

// One mainnet block. A quote re-priced faster than the chain moves learns nothing new.
constexpr int kQuotePollMs = 12000;
// Rows per page of the catalogue. The rest follows as the picker scrolls; nothing is cut.
constexpr int kCataloguePage = 100;

QString failure(const QString &why)
{
    return toJson(QJsonObject{{QStringLiteral("ok"), false}, {QStringLiteral("error"), why}});
}

// What a status read means for a swap nothing will follow. Only `awaitingApproval` is withdrawn,
// and not one the sender holds after its approval (`blocked`: the verified gate; `locked`: the
// account's history), which reads the same. `rejected` and `cancelled` ended with nothing sent.
// Anything else, a refusal or no reply is unresolved, with the reason.
struct CloseStep {
    enum Kind { Withdraw, Ended, Unresolved } kind = Unresolved;
    QString detail;
};
CloseStep closeStep(const QString &reply)
{
    if (reply.isEmpty())
        return {CloseStep::Unresolved, QStringLiteral("its status read got no reply")};
    const QJsonObject r = parseObject(reply);
    if (!r.value(QStringLiteral("ok")).toBool())
        return {CloseStep::Unresolved, QStringLiteral("its status read was refused: %1").arg(replyError(reply))};
    const QString status = r.value(QStringLiteral("status")).toString();
    if (status == QLatin1String("awaitingApproval")) {
        if (r.value(QStringLiteral("blocked")).toBool() || r.value(QStringLiteral("locked")).toBool())
            return {CloseStep::Unresolved, QStringLiteral("approved, and held by the sender: %1")
                                               .arg(r.value(QStringLiteral("reason")).toString())};
        return {CloseStep::Withdraw, status};
    }
    if (status == QLatin1String("rejected") || status == QLatin1String("cancelled"))
        return {CloseStep::Ended, status};
    const QString reason = r.value(QStringLiteral("reason")).toString();
    return {CloseStep::Unresolved, QStringLiteral("status %1%2").arg(status.isEmpty() ? QStringLiteral("not given") : status,
                                                                     reason.isEmpty() ? QString() : QStringLiteral(" (%1)").arg(reason))};
}

} // namespace

UniswapUiBackend::UniswapUiBackend()
{
    m_settings = QJsonObject{{QStringLiteral("slippageBps"), 50},
                             {QStringLiteral("autoSlippage"), true},
                             {QStringLiteral("deadlineMins"), 30}};

    m_dataLane.budgetMs = kTwoCallBudgetMs;
    m_dataLane.setLoading = [this](bool on) { setDataLoading(on); };
    m_dataLane.rerun = [this] { loadBalancesAndSwaps(); };

    m_quoteLane.budgetMs = kSwapClaimBudgetMs;
    m_quoteLane.setLoading = [this](bool on) { setQuoteLoading(on); };
    m_quoteLane.rerun = [this] {
        const bool wasEdit = m_quoteAgainInteractive;
        m_quoteAgainInteractive = false;
        runQuote(m_quoteRequest, wasEdit);
    };

    m_catalogueLane.budgetMs = kOneCallBudgetMs;
    m_catalogueLane.setLoading = [this](bool on) { setCatalogueLoading(on); };
    m_catalogueLane.rerun = [this] { runCatalogueSearch(); };
}

bool UniswapUiBackend::failed(const QString &reply, const QString &context)
{
    if (replyOk(reply))
        return false;
    setLastError(refusal(reply, context));
    return true;
}

Selection UniswapUiBackend::shown() const
{
    return selectionOf(selectedAccount(), activeNetworkJson());
}

ScopedState UniswapUiBackend::scopeSnapshot() const
{
    ScopedState s;
    s.at = shown();
    s.fresh = scopedDataFresh();
    s.balances = balancesJson();
    s.balancesRoute = balancesRoute();
    s.quote = quoteJson();
    s.quoteRequest = quoteRequestJson();
    s.quoteStale = quoteStale();
    s.swapError = swapError();
    s.swaps = swapsJson();
    s.tokens = tokensJson();
    s.catalogue = catalogueJson();
    s.feeTiers = feeTiersJson();
    s.verifiedProxy = verifiedProxyJson();
    return s;
}

void UniswapUiBackend::publishScope(const ScopedState &s)
{
    setScopedDataFresh(s.fresh);
    setBalancesJson(s.balances);
    setBalancesRoute(s.balancesRoute);
    setQuoteJson(s.quote);
    setQuoteRequestJson(s.quoteRequest);
    setQuoteStale(s.quoteStale);
    setSwapError(s.swapError);
    setSwapsJson(s.swaps);
    setTokensJson(s.tokens);
    setCatalogueJson(s.catalogue);
    setFeeTiersJson(s.feeTiers);
    setVerifiedProxyJson(s.verifiedProxy);
}

void UniswapUiBackend::publishSelection(const QString &account, const QString &networkJson)
{
    ScopedState s = scopeSnapshot();
    const Selection to = selectionOf(account, networkJson);
    const bool chainMoved = s.at.chainId != to.chainId;
    if (enterScope(s, to)) {
        ++m_dataGen;
        ++m_quoteGen;
        publishScope(s);
    }
    if (chainMoved)
        m_vpSilent = 0;
    UniswapUiSimpleSource::setSelectedAccount(account);
    UniswapUiSimpleSource::setActiveNetworkJson(networkJson);
}

bool UniswapUiBackend::adoptChain(int chainId)
{
    if (chainId == shown().chainId)
        return false;
    const QJsonArray all = QJsonDocument::fromJson(networksJson().toUtf8()).array();
    for (const QJsonValue &v : all) {
        const QJsonObject n = v.toObject();
        if (n.value(QStringLiteral("chainId")).toInt() == chainId) {
            setActiveNetworkJson(toJson(n));
            return true;
        }
    }
    setActiveNetworkJson(QStringLiteral("{\"chainId\":%1}").arg(chainId));
    return true;
}

bool UniswapUiBackend::beginLane(AsyncLane &lane, quint64 *slot)
{
    if (!takeLane(lane, slot))
        return false;
    lane.setLoading(true);
    QTimer::singleShot(lane.budgetMs + 1, this, [this, &lane] {
        if (!lane.busy())
            handOnLane(lane);
    });
    return true;
}

void UniswapUiBackend::handOnLane(AsyncLane &lane)
{
    if (laneFinish(lane) == LaneStep::Rerun)
        lane.rerun();
    else
        lane.setLoading(false);
}

bool UniswapUiBackend::beginClaim(InFlight &claim, quint64 *slot, const SetLoading &setLoading,
                                  int budgetMs)
{
    if (!claim.take(budgetMs, slot))
        return false;
    setLoading(true);
    QTimer::singleShot(budgetMs + 1, this, [this, &claim, setLoading] {
        if (!claim.busy())
            setLoading(false);
    });
    return true;
}

void UniswapUiBackend::setSelectedAccount(QString address)
{
    publishSelection(address, activeNetworkJson());
}

void UniswapUiBackend::setActiveNetworkJson(QString networkJson)
{
    publishSelection(selectedAccount(), networkJson);
}

void UniswapUiBackend::refreshSoon()
{
    QTimer::singleShot(0, this, [this] { refresh(); });
}

void UniswapUiBackend::surfaceSwapError(const QString &error)
{
    ScopedState s = scopeSnapshot();
    s.swapError = error;
    publishScope(s);
}

void UniswapUiBackend::applyVerifiedProxy(const QString &verdictJson)
{
    ScopedState s = scopeSnapshot();
    const VerdictApplied v = applyVerdict(s, verdictJson, m_vpSilent, kMaxSilentPolls);
    m_vpSilent = v.silent;
    publishScope(s);
    if (!v.poll || m_unloading)
        m_vpPoll.stop();
    else if (!m_vpPoll.isActive())
        m_vpPoll.start();
}

void UniswapUiBackend::onContextReady()
{
    setSettingsJson(toJson(m_settings));

    m_sendPoll.setInterval(kSendPollMs);
    QObject::connect(&m_sendPoll, &QTimer::timeout, this, [this] { pollSwap(); });
    m_pendingPoll.setInterval(kPendingPollMs);
    QObject::connect(&m_pendingPoll, &QTimer::timeout, this, [this] { refreshPending(); });
    m_vpPoll.setInterval(kVerifiedPollMs);
    QObject::connect(&m_vpPoll, &QTimer::timeout, this, [this] { pollVerifiedProxy(); });
    m_quotePoll.setInterval(kQuotePollMs);
    QObject::connect(&m_quotePoll, &QTimer::timeout, this, [this] {
        // A swap awaiting a human is settled, not being priced.
        if (m_quoteRequest.isEmpty() || !pendingRequestId().isEmpty())
            return;
        runQuote(m_quoteRequest, false);
    });

    // The backend relays what moved underneath it. Event callbacks re-enter on a clean stack;
    // none performs another module call inline.
    modules().uniswap_backend.onNetworks_changed([this](int) { refreshSoon(); });
    modules().uniswap_backend.onAccounts_changed([this](int) { refreshSoon(); });
    modules().uniswap_backend.onTokens_changed([this](int chainId) {
        if (chainId != shown().chainId)
            return;
        refreshSoon();
        runCatalogueSearch();
    });
    // A swap in flight moved, a receipt landed, or a row was written — the wallet's rows
    // included, so the re-read is checked against the selection on screen.
    modules().uniswap_backend.onSwap_status_changed([this](QString requestId) {
        if (requestId == pendingRequestId())
            QTimer::singleShot(0, this, [this] { pollSwap(); });
    });
    modules().uniswap_backend.onSwaps_changed([this](QString address) {
        if (address.isEmpty() || address.compare(selectedAccount(), Qt::CaseInsensitive) == 0)
            QTimer::singleShot(0, this, [this] { loadBalancesAndSwaps(); });
    });
    // A request of this app's was answered: pull the answer, on a clean stack.
    modules().bind_intents(kIntentsModule).onSettled([this](const QString &handle) {
        QTimer::singleShot(0, this, [this, handle] {
            if (handle == m_handoffAsk.handle)
                fetchIntentResult(m_handoffAsk, handle,
                                  [this](const QJsonObject &s) { setHandoffJson(toJson(s)); });
            else if (handle == m_unlockAsk.handle)
                fetchIntentResult(m_unlockAsk, handle, [this](const QJsonObject &s) { publishUnlock(s); });
            else if (handle == m_approvalAsk.handle)
                fetchIntentResult(m_approvalAsk, handle,
                                  [this](const QJsonObject &s) { publishApprovalAsk(s); });
        });
    });
    // Armed again: intents_module started over, and nothing it held settles.
    modules().bind_intents(kIntentsModule).onSubscriptionStatus([this](logos::SubStatus status, std::uint64_t generation) {
        if (status == logos::SubStatus::Armed && generation > 1)
            QTimer::singleShot(0, this, [this] { intentsRestarted(); });
    });

    refresh();
}

// ── asking other apps, through intents_module ──────────────────────────────────────────

void UniswapUiBackend::askThrough(IntentAsk &ask, const QString &intent, const QJsonObject &params,
                                  const QJsonObject &opened, const Publish &publish)
{
    withdraw(ask.begin(opened));
    publish(ask.state(QStringLiteral("asking")));
    if (!isContextReady() || m_unloading) {
        publish(ask.state(QStringLiteral("error"), QStringLiteral("failed")));
        return;
    }
    const int n = ask.number;
    ++m_requesting;
    modules().bind_intents(kIntentsModule).requestAsyncResult(intent, toJson(params),
        [this, &ask, n, publish](logos::AsyncResult<QString> reply) {
            --m_requesting;
            IntentAsk::Open stale;
            const QJsonObject s = ask.requested(n, reply.ok(), parseObject(reply.value), &stale);
            // Replaced meanwhile, or the app closing: what intents_module took is withdrawn.
            withdraw(stale);
            finishUnload();
            if (s.isEmpty())
                return;
            publish(s);
            // It may have settled before this reply.
            if (s.value(QStringLiteral("state")).toString() == QLatin1String("waiting"))
                fetchIntentResult(ask, ask.handle, publish);
        },
        Timeout(kIntentCallMs));
}

void UniswapUiBackend::fetchIntentResult(IntentAsk &ask, const QString &handle, const Publish &publish)
{
    if (handle.isEmpty() || handle != ask.handle || !isContextReady())
        return;
    modules().bind_intents(kIntentsModule).resultAsyncResult(handle, ask.receipt,
        [this, &ask, handle, publish](logos::AsyncResult<QString> reply) {
            bool again = false;
            const QJsonObject s = ask.resulted(handle, reply.ok(), parseObject(reply.value), &again);
            if (again) {
                qInfo().noquote() << "uniswap_ui: intents_module did not answer the result of" << handle << "; reading it again";
                QTimer::singleShot(kResultRetryMs, this, [this, &ask, handle, publish] {
                    fetchIntentResult(ask, handle, publish);
                });
                return;
            }
            if (!s.isEmpty())
                publish(s);
        },
        Timeout(kIntentCallMs));
}

void UniswapUiBackend::withdraw(const IntentAsk::Open &open)
{
    if (open.handle.isEmpty() || !isContextReady())
        return;
    // While the app closes, the unload waits for intents_module to take each withdrawal, up to
    // its deadline. Once it is done, nothing starts.
    if (m_unloading) {
        if (m_unloadDone || timeLeftMs(kIntentCallMs) <= 0) {
            qInfo().noquote() << "uniswap_ui: request" << open.handle << "is not withdrawn: the app has closed";
            return;
        }
        ++m_withdrawing;
        modules().bind_intents(kIntentsModule).cancelAsyncResult(open.handle, open.receipt,
            [this](logos::AsyncResult<QString>) {
                --m_withdrawing;
                finishUnload();
            },
            Timeout(timeLeftMs(kIntentCallMs)));
        return;
    }
    modules().bind_intents(kIntentsModule).cancelAsyncResult(open.handle, open.receipt,
        [](logos::AsyncResult<QString>) {}, Timeout(kIntentCallMs));
}

LogosShutdown UniswapUiBackend::aboutToUnload()
{
    // The asks still open are withdrawn: nobody is left here to hear their answers. One whose
    // request() call is still on its way is withdrawn when its reply brings the handle. The provider
    // isn't told: what it shows stays up. The swap waiting on a signer is closed (closeSwap), and so
    // is any swap a submit still on its way makes. The unload waits for all of it, up to its
    // deadline. From here on nothing new starts: the polls stop, and the slots, the events and the
    // replies' continuations call no module but these, and none at all once the unload is done.
    m_unloading = true;
    m_unloadDeadline.setRemainingTime(kUnloadDeadlineMs);
    for (QTimer *poll : {&m_sendPoll, &m_pendingPoll, &m_vpPoll, &m_quotePoll})
        poll->stop();
    for (IntentAsk *ask : {&m_handoffAsk, &m_unlockAsk, &m_approvalAsk})
        withdraw(ask->drop());
    if (!pendingRequestId().isEmpty())
        closeSwap(pendingRequestId(), QStringLiteral("waiting on a signer"));
    m_unloadWaits = m_requesting > 0 || m_withdrawing > 0 || m_submitsOut > 0 || m_closingCalls > 0;
    if (m_unloadWaits) {
        qInfo().noquote() << "uniswap_ui: closing once" << m_submitsOut << "submit(s)," << m_closingCalls
                          << "swap read(s) or withdrawal(s)," << m_requesting << "request(s) and"
                          << m_withdrawing << "withdrawal(s) of requests are answered, or in"
                          << kUnloadDeadlineMs << "ms";
        QTimer::singleShot(kUnloadDeadlineMs, Qt::PreciseTimer, this, [this] { unloadDeadlineReached(); });
        return LogosShutdown::Asynchronous;
    }
    m_unloadDone = true;
    return LogosShutdown::Synchronous;
}

// unloadFinished() runs once: after the last reply, or at the deadline.
void UniswapUiBackend::finishUnload()
{
    if (!m_unloadWaits || m_requesting > 0 || m_withdrawing > 0 || m_submitsOut > 0 || m_closingCalls > 0)
        return;
    m_unloadWaits = false;
    m_unloadDone = true;
    unloadFinished();
}

void UniswapUiBackend::unloadDeadlineReached()
{
    if (!m_unloadWaits)
        return;
    // Every swap still being closed, and every submit still out, is unresolved: logged, never
    // reported as cleaned up. A reply that comes after this starts nothing.
    for (auto it = m_closingSwaps.cbegin(); it != m_closingSwaps.cend(); ++it)
        swapUnresolved(it.key(), it->why, it->step + QStringLiteral(" by the unload's deadline"));
    m_closingSwaps.clear();
    if (m_submitsOut > 0)
        qWarning().noquote() << "uniswap_ui:" << m_submitsOut
                             << "submit(s) unresolved at close: no answer by the unload's deadline, so whether"
                                " a swap was made is not known (outcome not known at close)";
    if (m_requesting > 0 || m_withdrawing > 0)
        qInfo().noquote() << "uniswap_ui: closing with" << m_requesting << "request(s) and" << m_withdrawing
                          << "withdrawal(s) unanswered";
    m_unloadWaits = false;
    m_unloadDone = true;
    unloadFinished();
}

int UniswapUiBackend::timeLeftMs(int budgetMs) const
{
    if (!m_unloading)
        return budgetMs;
    const qint64 left = m_unloadDeadline.remainingTime();
    return left < 0 ? budgetMs : int(qMin<qint64>(left, budgetMs));
}

void UniswapUiBackend::askManageAccounts()
{
    const QString intent = QStringLiteral("evm.accounts.manage");
    askThrough(m_handoffAsk, intent, QJsonObject(), QJsonObject{{QStringLiteral("intent"), intent}},
               [this](const QJsonObject &s) { setHandoffJson(toJson(s)); });
}

void UniswapUiBackend::askConfigureTokenLists()
{
    const QString intent = QStringLiteral("evm.token_lists.configure");
    askThrough(m_handoffAsk, intent, QJsonObject(), QJsonObject{{QStringLiteral("intent"), intent}},
               [this](const QJsonObject &s) { setHandoffJson(toJson(s)); });
}

void UniswapUiBackend::askUnlockWallets(QString paramsJson)
{
    askThrough(m_unlockAsk, QStringLiteral("wallets.unlock"), parseObject(paramsJson), QJsonObject(),
               [this](const QJsonObject &s) { publishUnlock(s); });
}

void UniswapUiBackend::publishUnlock(const QJsonObject &s)
{
    setUnlockJson(toJson(s));
    // Unlocked, or not known (`timeout`, `failed`: the Signer may have unlocked them all the
    // same): the wallets are read again.
    const QString state = s.value(QStringLiteral("state")).toString();
    const QString error = s.value(QStringLiteral("error")).toString();
    if (state == QLatin1String("ok")
        || (state == QLatin1String("error")
            && (error == QLatin1String("timeout") || error == QLatin1String("failed")))) {
        qInfo().noquote() << "uniswap_ui: wallets.unlock ended" << (state == QLatin1String("ok") ? state : error)
                          << "; reading the wallets again";
        refresh();
    }
}

void UniswapUiBackend::setApprovalHandle(const QString &handle)
{
    if (handle == pendingApprovalHandle())
        return;
    // The signer asked about the previous swap has nothing left to approve.
    if (!pendingApprovalHandle().isEmpty())
        withdraw(m_approvalAsk.drop());
    setPendingApprovalHandle(handle);
    if (handle.isEmpty())
        return;
    askThrough(m_approvalAsk, QStringLiteral("evm.signing.approve"),
               QJsonObject{{QStringLiteral("handle"), handle}},
               QJsonObject{{QStringLiteral("handle"), handle}},
               [this](const QJsonObject &s) { publishApprovalAsk(s); });
}

void UniswapUiBackend::publishApprovalAsk(const QJsonObject &state)
{
    // Published first: the view reads it against the swap still waiting. Only the pending
    // swap's ask publishes: setApprovalHandle drops the ask whenever the handle moves.
    setApprovalAskJson(toJson(state));
    if (state.value(QStringLiteral("state")).toString() == QLatin1String("error")
        && intentPathIsClosed(state.value(QStringLiteral("error")).toString()))
        cancelSwap();
}

void UniswapUiBackend::intentsRestarted()
{
    qInfo() << "uniswap_ui: intents_module started over; its requests are gone";
    const QJsonObject handoff = m_handoffAsk.restarted();
    if (!handoff.isEmpty())
        setHandoffJson(toJson(handoff));
    // Through publishUnlock: the Signer may have unlocked the wallets before it went, so they are
    // read again.
    const QJsonObject unlock = m_unlockAsk.restarted();
    if (!unlock.isEmpty())
        publishUnlock(unlock);
    const QJsonObject approval = m_approvalAsk.restarted();
    if (!approval.isEmpty())
        publishApprovalAsk(approval);
}

void UniswapUiBackend::loadNetwork()
{
    const QString all = modules().uniswap_backend.networks();
    if (failed(all, QStringLiteral("networks"))) {
        setNetworksJson(QStringLiteral("[]"));
        setActiveNetworkJson(QStringLiteral("{}"));
        if (!m_networkRetry) {
            m_networkRetry = true;
            QTimer::singleShot(kVerifiedPollMs, this, [this] {
                m_networkRetry = false;
                refresh();
            });
        }
        if (!m_vpPoll.isActive())
            m_vpPoll.start();
        return;
    }

    const QJsonArray choices = parseObject(all).value(QStringLiteral("networks")).toArray();
    setNetworksJson(toJson(choices));
    const int chosen = chooseChain(choices, shown().chainId);
    if (chosen == 0) {
        setActiveNetworkJson(QStringLiteral("{}"));
    } else if (adoptChain(chosen)) {
        m_refreshAgain = true;
    }

    if (shown().chainId == 0)
        return;
    const QString tokens = modules().uniswap_backend.tokens(shown().chainId);
    ScopedState s = scopeSnapshot();
    const Applied t = applyTokens(s, tokens);
    publishScope(s);
    if (!t.error.isEmpty())
        setLastError(t.error);
}

void UniswapUiBackend::loadAccounts()
{
    const QString reply = modules().uniswap_backend.accounts();
    if (failed(reply, QStringLiteral("accounts")))
        return;
    setAccountsJson(member(reply, "accounts"));
    // Names are a courtesy the backend omits when the keystore could not give them.
    const QJsonObject names = parseObject(reply);
    if (names.contains(QStringLiteral("labels")))
        setAccountLabelsJson(member(reply, "labels"));
    if (names.contains(QStringLiteral("wallets")))
        setAccountWalletsJson(member(reply, "wallets"));
    // Absent from a backend that read the keystore alone; the picker then shows addresses.
    if (names.contains(QStringLiteral("roster")))
        setAccountRosterJson(member(reply, "roster"));
    // Which wallets are still locked in the Signer app, for the view's banner.
    if (names.contains(QStringLiteral("signerWallets")))
        setSignerWalletsJson(member(reply, "signerWallets"));

    const QJsonArray list = QJsonDocument::fromJson(accountsJson().toUtf8()).array();
    const bool stillThere = std::any_of(list.begin(), list.end(), [this](const QJsonValue &v) {
        return v.toString().compare(selectedAccount(), Qt::CaseInsensitive) == 0;
    });
    if (!stillThere)
        setSelectedAccount(list.isEmpty() ? QString() : list.first().toString());
}

void UniswapUiBackend::loadBalancesAndSwaps()
{
    if (m_unloading)
        return;
    if (selectedAccount().isEmpty()) {
        ScopedState s = scopeSnapshot();
        applyNoAccount(s);
        publishScope(s);
        setSweep(false);
        setDataLoading(false);
        return;
    }
    quint64 slot = 0;
    if (!beginLane(m_dataLane, &slot))
        return;

    const quint64 gen = m_dataGen;
    const QString who = selectedAccount();
    const int chainId = shown().chainId;
    modules().uniswap_backend.balancesAsyncResult(chainId, who, QString(),
        [this, gen, who, chainId, slot](logos::AsyncResult<QString> bal) {
            if (!m_dataLane.owns(slot))
                return;
            if (gen == m_dataGen) {
                ScopedState s = scopeSnapshot();
                const Applied a = applyBalances(s, bal.ok() ? bal.value : QString());
                publishScope(s);
                if (!a.error.isEmpty())
                    setLastError(a.error);
            }
            if (m_unloading) {  // the swaps aren't read: the app is closing
                m_dataLane.release(slot);
                return;
            }
            modules().uniswap_backend.swapsAsyncResult(who, chainId,
                [this, gen, slot](logos::AsyncResult<QString> hist) {
                    m_dataLane.release(slot);
                    if (!m_dataLane.owns(slot))
                        return;
                    if (gen == m_dataGen) {
                        ScopedState s = scopeSnapshot();
                        const SwapsApplied h = applySwaps(s, hist.ok() ? hist.value : QString());
                        if (h.sweep != SweepVerdict::Unchanged)
                            setSweep(h.sweep == SweepVerdict::Run);
                        publishScope(s);
                    }
                    handOnLane(m_dataLane);
                },
                Timeout(kCallBudgetMs));
        },
        Timeout(kCallBudgetMs));
}

void UniswapUiBackend::setSweep(bool due)
{
    if (!due || m_unloading)
        m_pendingPoll.stop();
    else if (!m_pendingPoll.isActive())
        m_pendingPoll.start();
    setSweepingReceipts(due);
}

void UniswapUiBackend::loadFeeTiers()
{
    if (m_unloading)
        return;
    quint64 slot = 0;
    if (!beginClaim(m_feesInFlight, &slot, [this](bool on) { setFeeTiersLoading(on); }))
        return;
    const quint64 gen = m_dataGen;
    modules().uniswap_backend.fee_tiersAsyncResult(shown().chainId,
        [this, gen, slot](logos::AsyncResult<QString> res) {
            m_feesInFlight.release(slot);
            if (!m_feesInFlight.isCurrent(slot) || gen != m_dataGen)
                return;
            ScopedState s = scopeSnapshot();
            applyFeeTiers(s, res.ok() ? res.value : QString());
            publishScope(s);
            setFeeTiersLoading(false);
        },
        Timeout(kCallBudgetMs));
}

void UniswapUiBackend::refresh()
{
    // Also loadNetwork's retry and the events' refreshes: nothing is read once the app closes.
    if (m_unloading)
        return;
    if (m_inFlight) {
        m_refreshAgain = true;
        return;
    }
    m_inFlight = true;
    setLastError(QString());

    loadNetwork();
    loadAccounts();
    loadBalancesAndSwaps();
    loadFeeTiers();
    // Also what starts the verdict poll: nothing else does on a healthy start.
    refreshVerifiedProxy();

    m_inFlight = false;
    if (m_refreshAgain) {
        m_refreshAgain = false;
        refreshSoon();
    }
}

void UniswapUiBackend::selectAccount(QString address)
{
    setSelectedAccount(address);
    loadBalancesAndSwaps();
}

void UniswapUiBackend::selectNetwork(int chainId)
{
    if (!adoptChain(chainId))
        return;
    refresh();
}

void UniswapUiBackend::refreshSwaps()
{
    loadBalancesAndSwaps();
}

void UniswapUiBackend::searchTokens(QString query)
{
    m_catalogueQuery = query;
    m_catalogueChain = shown().chainId;
    m_catalogueOffset = 0;
    runCatalogueSearch();
}

void UniswapUiBackend::loadMoreCatalogue()
{
    // The next page of the answer on screen. Nothing while a call is live — the picker asks
    // again as it scrolls — and nothing once the answer said it was complete.
    if (m_catalogueLane.busy())
        return;
    const QJsonObject cur = parseObject(catalogueJson());
    if (!cur.value(QStringLiteral("hasMore")).toBool())
        return;
    m_catalogueOffset = cur.value(QStringLiteral("tokens")).toArray().size();
    runCatalogueSearch();
}

void UniswapUiBackend::runCatalogueSearch()
{
    if (m_unloading)
        return;
    quint64 slot = 0;
    if (!beginLane(m_catalogueLane, &slot))
        return;
    const quint64 gen = m_dataGen;
    const int offset = m_catalogueOffset;
    const QString query = m_catalogueQuery;
    // ASYNC, and the query goes to the backend: the embedded Uniswap list is thousands of
    // rows, so matching it here would mean pulling all of them across the wire.
    modules().uniswap_backend.catalogueAsyncResult(
        m_catalogueChain, m_catalogueQuery, offset, kCataloguePage,
        [this, gen, slot, offset, query](logos::AsyncResult<QString> res) {
            m_catalogueLane.release(slot);
            if (!m_catalogueLane.owns(slot))
                return;
            // A page for a question the user has since changed adds nothing: the re-run
            // queued behind this call asks the new one from its first row.
            const bool stalePage = offset > 0 && query != m_catalogueQuery;
            if (gen == m_dataGen && !stalePage) {
                ScopedState s = scopeSnapshot();
                const QString reply = res.ok() ? res.value : QString();
                const Applied a = offset == 0 ? applyCatalogue(s, reply)
                                              : applyCataloguePage(s, reply, offset);
                publishScope(s);
                if (!a.error.isEmpty())
                    setLastError(a.error);
            }
            handOnLane(m_catalogueLane);
        },
        Timeout(kCallBudgetMs));
}

void UniswapUiBackend::quote(QString requestJson)
{
    runQuote(requestJson, true);
}

void UniswapUiBackend::runQuote(const QString &requestJson, bool interactive)
{
    if (m_unloading)
        return;
    if (requestJson != m_quoteRequest)
        ++m_quoteGen;
    m_quoteRequest = requestJson;
    ScopedState s = scopeSnapshot();
    enterQuoteRequest(s, requestJson);
    if (interactive)
        s.swapError.clear();
    publishScope(s);
    // An incomplete form, or an amount of nothing, is nothing to price and not an error.
    if (!describesASwap(requestJson) || isNothing(requestJson)) {
        setQuoteLoading(false);
        return;
    }

    quint64 slot = 0;
    if (!beginLane(m_quoteLane, &slot)) {
        m_quoteAgainInteractive = m_quoteAgainInteractive || interactive;
        return;
    }
    const quint64 gen = m_dataGen;
    const quint64 qgen = m_quoteGen;
    const QString priced = requestJson;
    // ASYNC: the backend quotes (a Multicall3 batch of tens of quoter calls) and has the sender
    // price the calls, in one allowance, and QML calls this on every keystroke. A form the
    // backend refuses comes back in words, like any other refusal.
    modules().uniswap_backend.quoteAsyncResult(withChain(requestJson, shown().chainId),
        [this, gen, qgen, slot, priced, interactive](logos::AsyncResult<QString> res) {
            m_quoteLane.release(slot);
            if (!m_quoteLane.owns(slot))
                return;
            if (gen == m_dataGen && qgen == m_quoteGen) {
                ScopedState st = scopeSnapshot();
                applyQuote(st, res.ok() ? res.value : failure(QStringLiteral("the swap backend did not answer")),
                           priced, interactive);
                publishScope(st);
            }
            handOnLane(m_quoteLane);
        },
        Timeout(kSwapCallBudgetMs));
}

void UniswapUiBackend::setQuoteAutoRefresh(bool on)
{
    ScopedState s = scopeSnapshot();
    if (!on) {
        m_quotePoll.stop();
        ++m_quoteGen;
        m_quoteRequest.clear();
        withdrawQuote(s);
        publishScope(s);
        return;
    }
    s.swapError.clear();
    publishScope(s);
    if (!m_quotePoll.isActive() && !m_unloading)
        m_quotePoll.start();
}

void UniswapUiBackend::setSettings(QString settingsJson)
{
    const QJsonObject o = parseObject(settingsJson);
    QJsonObject next = m_settings;
    if (o.contains(QStringLiteral("slippageBps"))) {
        const int bps = o.value(QStringLiteral("slippageBps")).toInt(-1);
        if (bps < 0 || bps > 5000) {
            surfaceSwapError(QStringLiteral("slippage must be between 0 and 5000 basis points"));
            return;
        }
        next.insert(QStringLiteral("slippageBps"), bps);
    }
    if (o.contains(QStringLiteral("autoSlippage")))
        next.insert(QStringLiteral("autoSlippage"), o.value(QStringLiteral("autoSlippage")).toBool());
    if (o.contains(QStringLiteral("deadlineMins"))) {
        const int mins = o.value(QStringLiteral("deadlineMins")).toInt(-1);
        if (mins < 1 || mins > 4320) {
            surfaceSwapError(QStringLiteral("the deadline must be between 1 minute and 3 days"));
            return;
        }
        next.insert(QStringLiteral("deadlineMins"), mins);
    }
    m_settings = next;
    setSettingsJson(toJson(m_settings));
}

void UniswapUiBackend::submitSwap(QString requestJson)
{
    // One swap at a time, guarded here: the view's copy of what is pending lags, so a second
    // submit can arrive after the first was taken. It would start a second swap, and the first
    // would wait in the Signer with nothing following it. Refused untouched: the state is the
    // first submit's.
    if (m_unloading)
        return;
    if (m_submitting || !pendingRequestId().isEmpty()) {
        qInfo() << "uniswap_ui: a submit while another swap is"
                << (m_submitting ? "being handed over" : "waiting on a signer") << "was refused";
        return;
    }
    quint64 slot = 0;
    if (!beginClaim(m_submitInFlight, &slot, [this](bool on) {
            // The claim lapsing with the submit still open: no answer came. The backend may
            // have made the swap, so it is reported as not known, never as not made.
            if (!on && m_submitting) {
                m_submitting = false;
                qInfo() << "uniswap_ui: a submit got no answer from uniswap_backend; whether the swap was made is not known";
                setSwapSubmitUnknown(true);
                setSwapSubmitting(false);
            }
        }, kSwapClaimBudgetMs))
        return;
    ScopedState s = scopeSnapshot();
    s.swapError.clear();
    publishScope(s);
    m_submitting = true;
    setSwapSubmitUnknown(false);
    setSwapSubmitting(true);
    const quint64 gen = m_dataGen;
    // Counted until its reply: the unload waits for it, as it may make a swap.
    ++m_submitsOut;
    // The backend builds the swap afresh (the figures on screen may be a block old, and the
    // minimum and the deadline are set from this build) and asks the sender to make it.
    modules().uniswap_backend.swapAsyncResult(withChain(requestJson, shown().chainId),
        [this, gen, slot](logos::AsyncResult<QString> sent) {
            --m_submitsOut;
            const bool current = m_submitInFlight.isCurrent(slot);
            m_submitInFlight.release(slot);
            if (m_unloading) {
                m_submitting = false;
                submitAnsweredAtUnload(sent.ok(), sent.value, QString::fromStdString(sent.error.code));
                finishUnload();
                return;
            }
            if (!current) {
                // Given up on, and a newer submit has taken over since.
                if (sent.ok() && replyOk(sent.value))
                    withdrawLateSwap(parseObject(sent.value).value(QStringLiteral("requestId")).toString());
                return;
            }
            m_submitting = false;
            if (!sent.ok()) {
                // The call failed or timed out, which says nothing about whether the backend
                // made the swap.
                qInfo() << "uniswap_ui: a submit's call failed; whether the swap was made is not known";
                setSwapSubmitUnknown(true);
                setSwapSubmitting(false);
                return;
            }
            // An answer, even a late one, settles what was not known.
            setSwapSubmitUnknown(false);
            ScopedState after = scopeSnapshot();
            const SendApplied a = applySend(after, sent.value, selectionHeld(gen));
            publishScope(after);
            if (a.accepted) {
                setLastSwapOutcomeJson(QString());
                setApprovalHandle(a.handle);
                setPendingRequestId(a.requestId);
                m_sendPoll.start();
            }
            // Last, so the view never sees the submit over before what it came to.
            setSwapSubmitting(false);
        },
        Timeout(kSwapCallBudgetMs));
}

void UniswapUiBackend::withdrawLateSwap(const QString &requestId)
{
    if (requestId.isEmpty())
        return;
    qInfo().noquote() << "uniswap_ui: swap" << requestId << "was made after its submit was given up on; closing it";
    closeSwap(requestId, QStringLiteral("made after its submit was given up on"));
}

void UniswapUiBackend::submitAnsweredAtUnload(bool callOk, const QString &reply, const QString &callError)
{
    if (!callOk) {
        qWarning().noquote() << "uniswap_ui: a submit is unresolved at close: its call failed (" << callError
                             << "), so whether a swap was made is not known (outcome not known at close)";
        return;
    }
    const QString made = parseObject(reply).value(QStringLiteral("requestId")).toString();
    if (!replyOk(reply) || made.isEmpty()) {
        qInfo().noquote() << "uniswap_ui: a submit answered as the app closed made no swap:"
                          << (reply.isEmpty() ? QStringLiteral("no answer") : replyError(reply));
        return;
    }
    closeSwap(made, QStringLiteral("made by a submit answered as the app closed"));
}

void UniswapUiBackend::swapUnresolved(const QString &requestId, const QString &why, const QString &reason) const
{
    qWarning().noquote() << "uniswap_ui: swap" << requestId << QStringLiteral("(%1)").arg(why)
                         << (m_unloading ? "is unresolved at close:" : "is unresolved:") << reason
                         << "- nothing here follows it; the Signer and the swaps list show how it ends";
}

void UniswapUiBackend::closeSwap(const QString &requestId, const QString &why)
{
    if (requestId.isEmpty() || m_closingSwaps.contains(requestId))
        return;
    if (m_unloadDone || timeLeftMs(kCallBudgetMs) <= 0 || !isContextReady()) {
        swapUnresolved(requestId, why, QStringLiteral("the app had closed before its status could be read"));
        return;
    }
    m_closingSwaps.insert(requestId, {why, QStringLiteral("its status read got no reply")});
    ++m_closingCalls;
    // Its status first: if a person approved it, this read broadcasts it, which honours the
    // approval. Asynchronous, so it never blocks the unload, which waits for it.
    modules().uniswap_backend.swap_statusAsyncResult(requestId,
        [this, requestId](logos::AsyncResult<QString> res) {
            --m_closingCalls;
            closeSwapRead(requestId, res.ok() ? res.value : QString());
            finishUnload();
        },
        Timeout(timeLeftMs(kCallBudgetMs)));
}

void UniswapUiBackend::closeSwapRead(const QString &requestId, const QString &reply)
{
    const auto it = m_closingSwaps.find(requestId);
    if (it == m_closingSwaps.end())
        return;  // logged at the unload's deadline
    const QString why = it->why;
    const CloseStep step = closeStep(reply);
    if (step.kind == CloseStep::Ended) {
        m_closingSwaps.erase(it);
        qInfo().noquote() << "uniswap_ui: swap" << requestId << QStringLiteral("(%1)").arg(why)
                          << "had already ended:" << step.detail;
        return;
    }
    if (step.kind == CloseStep::Unresolved) {
        m_closingSwaps.erase(it);
        swapUnresolved(requestId, why, step.detail);
        return;
    }
    // Still awaiting approval, as read just now: withdrawn. The sender's cancel doesn't ask the
    // signer manager, so an approval landing between that read and this cancel is still undone
    // (logos-evm-tx-sender-module#17).
    if (m_unloadDone || timeLeftMs(kCallBudgetMs) <= 0) {
        m_closingSwaps.erase(it);
        swapUnresolved(requestId, why, QStringLiteral("awaiting approval, with no time left to withdraw it"));
        return;
    }
    it->step = QStringLiteral("its withdrawal got no reply");
    ++m_closingCalls;
    modules().uniswap_backend.cancel_swapAsyncResult(requestId,
        [this, requestId](logos::AsyncResult<QString> res) {
            --m_closingCalls;
            closeSwapWithdrawn(requestId, res.ok() ? res.value : QString());
            finishUnload();
        },
        Timeout(timeLeftMs(kCallBudgetMs)));
}

void UniswapUiBackend::closeSwapWithdrawn(const QString &requestId, const QString &reply)
{
    const auto it = m_closingSwaps.find(requestId);
    if (it == m_closingSwaps.end())
        return;  // logged at the unload's deadline
    const QString why = it->why;
    m_closingSwaps.erase(it);
    const QJsonObject r = parseObject(reply);
    if (replyOk(reply) && r.value(QStringLiteral("final")).toBool()
        && r.value(QStringLiteral("status")).toString() == QLatin1String("cancelled")) {
        qInfo().noquote() << "uniswap_ui: swap" << requestId << QStringLiteral("(%1)").arg(why) << "is withdrawn";
        return;
    }
    // Refused, most likely because its broadcast is claimed: a person approved it meanwhile.
    swapUnresolved(requestId, why, reply.isEmpty() ? QStringLiteral("its withdrawal got no reply")
                                                   : QStringLiteral("its withdrawal was refused: %1").arg(replyError(reply)));
}

void UniswapUiBackend::pollSwap()
{
    if (m_unloading)
        return;
    if (pendingRequestId().isEmpty()) {
        m_sendPoll.stop();
        return;
    }
    quint64 slot = 0;
    if (!beginClaim(m_pollInFlight, &slot, [this](bool on) { setSwapPolling(on); }))
        return;
    const QString id = pendingRequestId();
    // ASYNC: `send_status` IS the broadcast — the first poll after the approval collects the
    // signatures and sends every leg, which is seconds on a real node.
    modules().uniswap_backend.swap_statusAsyncResult(id,
        [this, slot, id](logos::AsyncResult<QString> res) {
            m_pollInFlight.release(slot);
            if (!m_pollInFlight.isCurrent(slot))
                return;
            setSwapPolling(false);
            if (id != pendingRequestId())
                return;
            const QString reply = res.ok() ? res.value : QString();
            // Silence is not an outcome, and neither is anything the backend calls not final:
            // a send still moving, or a refusal that left it untouched. The next tick asks again.
            if (reply.isEmpty() || !parseObject(reply).value(QStringLiteral("final")).toBool())
                return;
            if (failed(reply, QStringLiteral("swap"))) {
                m_sendPoll.stop();
                setApprovalHandle(QString());
                setPendingRequestId(QString());
                return;
            }
            const QJsonObject settled = parseObject(reply);
            const QString status = settled.value(QStringLiteral("status")).toString();

            m_sendPoll.stop();
            QJsonObject outcome{{QStringLiteral("status"), status}};
            for (const auto &key : {QStringLiteral("hash"), QStringLiteral("reason")}) {
                const QString v = settled.value(key).toString();
                if (!v.isEmpty())
                    outcome.insert(key, v);
            }
            outcome.insert(QStringLiteral("hashes"), settled.value(QStringLiteral("hashes")).toArray());
            // Published BEFORE the pending id clears, so the waiting dialog is never
            // replaced by nothing.
            setLastSwapOutcomeJson(toJson(outcome));
            setApprovalHandle(QString());
            setPendingRequestId(QString());
            refresh();
            const QString reason = settled.value(QStringLiteral("reason")).toString();
            if (status != QLatin1String("broadcast") && !reason.isEmpty())
                setLastError(QStringLiteral("swap %1: %2").arg(status, reason));
        },
        Timeout(kCallBudgetMs));
}

void UniswapUiBackend::cancelSwap()
{
    if (m_unloading)
        return;
    const QString id = pendingRequestId();
    if (id.isEmpty())
        return;
    // Refused once the broadcast is claimed: the swap may be on its way, and the poll says how
    // it ends. Taken, the reply is the cancelled swap. `cancel_swap` is SYNC and dispatches
    // queued events inline: a poll that settled this swap inside it stands.
    const QString reply = modules().uniswap_backend.cancel_swap(id);
    if (pendingRequestId() != id)
        return;
    const QJsonObject cancelled = parseObject(reply);
    if (!replyOk(reply) || !cancelled.value(QStringLiteral("final")).toBool()) {
        setLastError(QStringLiteral("cancel: %1").arg(
            reply.isEmpty() ? QStringLiteral("the swap backend did not answer") : replyError(reply)));
        return;
    }
    m_sendPoll.stop();
    QJsonObject outcome{{QStringLiteral("status"), cancelled.value(QStringLiteral("status")).toString()}};
    const QString reason = cancelled.value(QStringLiteral("reason")).toString();
    if (!reason.isEmpty())
        outcome.insert(QStringLiteral("reason"), reason);
    setLastSwapOutcomeJson(toJson(outcome));
    setApprovalHandle(QString());
    setPendingRequestId(QString());
}

void UniswapUiBackend::pollVerifiedProxy()
{
    if (m_vpInFlight.busy())
        applyVerifiedProxy(QString());
    else
        refreshVerifiedProxy();
}

void UniswapUiBackend::refreshVerifiedProxy()
{
    if (m_unloading)
        return;
    quint64 slot = 0;
    if (!m_vpInFlight.take(kOneCallBudgetMs, &slot))
        return;
    if (shown().chainId == 0) {
        m_vpInFlight.release(slot);
        applyVerifiedProxy(QString());
        return;
    }
    modules().uniswap_backend.verdictAsyncResult(shown().chainId,
        [this, slot](logos::AsyncResult<QString> verdict) {
            m_vpInFlight.release(slot);
            applyVerifiedProxy(verdict.ok() ? verdict.value : QString());
        },
        Timeout(kCallBudgetMs));
}

void UniswapUiBackend::refreshPending()
{
    // Reading the swaps sweeps the receipts that are due first.
    loadBalancesAndSwaps();
}
