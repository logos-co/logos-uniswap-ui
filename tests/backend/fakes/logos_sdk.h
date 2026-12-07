#pragma once

// The logos_sdk.h logos-module-builder generates for uniswap_ui_backend, faked: the calls
// UniswapUiBackend makes, with the generated signatures (`nix build .#generate`). Every call is
// named in `calls`, "<module>.<method>". uniswap_backend answers its synchronous reads with one
// network, one account and no tokens (`networks` can be set to a refusal), and holds every
// asynchronous call's callback, and the Timeout it was given, for the test to answer; its events'
// handlers are kept to fire. intents_module holds request(), result() and cancel() the same way,
// and keeps its subscription-status handler.

#include <QCoreApplication>
#include <QList>
#include <QMap>
#include <QString>
#include <QStringList>

#include <cstdint>
#include <functional>
#include <string>
#include <type_traits>
#include <utility>

#include "logos_module_context.h"

struct Timeout {
    Timeout() = default;
    explicit Timeout(int ms) : ms(ms) {}
    int ms = 0;
};

namespace logos {
struct CallError {
    std::string code;
    std::string message;
    std::string origin;
    bool ok() const { return code.empty(); }
};
template <typename T>
struct AsyncResult {
    T value{};
    CallError error;
    bool ok() const { return error.ok(); }
};
enum class SubStatus { Armed = 1, Lost = 2, Abandoned = 3, Held = 4 };
} // namespace logos

using Callback = std::function<void(logos::AsyncResult<QString>)>;

// The calls and the callbacks they hold, shared by uniswap_backend and intents_module.
struct Calls {
    QStringList names;
    QMap<QString, QList<Callback>> held;
    // The Timeout each asynchronous call was given, in ms, by name, in order.
    QMap<QString, QList<int>> timeouts;
    std::function<void(logos::SubStatus, std::uint64_t)> subscription;

    template <typename T> static void pick(Callback& out, int& ms, T&& t) {
        if constexpr (std::is_same_v<std::decay_t<T>, Timeout>) ms = t.ms;
        else if constexpr (std::is_invocable_v<T, logos::AsyncResult<QString>>) out = Callback(std::forward<T>(t));
    }
    template <typename... A> void hold(const QString& name, A&&... a) {
        names << name;
        Callback cb;
        int ms = -1;
        (pick(cb, ms, std::forward<A>(a)), ...);
        held[name].append(cb);
        timeouts[name].append(ms);
    }
    // Answers the oldest call of `name` held, with `reply`.
    void answer(const QString& name, const QString& reply) {
        if (held.value(name).isEmpty()) return;
        logos::AsyncResult<QString> r;
        r.value = reply;
        held[name].takeFirst()(r);
    }
    // The oldest call of `name` held fails: no reply, with `code`.
    void fail(const QString& name, const std::string& code = "timeout") {
        if (held.value(name).isEmpty()) return;
        logos::AsyncResult<QString> r;
        r.error.code = code;
        held[name].takeFirst()(r);
    }
};

struct UniswapBackend {
    Calls* calls = nullptr;
    QString networksReply = QStringLiteral(R"({"ok":true,"networks":[{"chainId":1,"name":"Ethereum"}]})");
    std::function<void(int)> networksChanged, accountsChanged, tokensChanged;
    std::function<void(QString)> swapStatusChanged, swapsChanged;

    template <typename F> bool onNetworks_changed(F f) { networksChanged = f; return true; }
    template <typename F> bool onAccounts_changed(F f) { accountsChanged = f; return true; }
    template <typename F> bool onTokens_changed(F f) { tokensChanged = f; return true; }
    template <typename F> bool onSwap_status_changed(F f) { swapStatusChanged = f; return true; }
    template <typename F> bool onSwaps_changed(F f) { swapsChanged = f; return true; }

    template <typename... A> QString networks(A&&...) { calls->names << "uniswap_backend.networks"; return networksReply; }
    template <typename... A> QString accounts(A&&...) {
        calls->names << "uniswap_backend.accounts";
        return QStringLiteral(R"({"ok":true,"accounts":["0xabc"]})");
    }
    template <typename... A> QString tokens(A&&...) {
        calls->names << "uniswap_backend.tokens";
        return QStringLiteral(R"({"ok":true,"tokens":[]})");
    }
    template <typename... A> QString cancel_swap(A&&...) {
        calls->names << "uniswap_backend.cancel_swap";
        return QStringLiteral(R"({"ok":false})");
    }
    template <typename... A> void balancesAsyncResult(A&&... a) { calls->hold("uniswap_backend.balances", std::forward<A>(a)...); }
    template <typename... A> void swapsAsyncResult(A&&... a) { calls->hold("uniswap_backend.swaps", std::forward<A>(a)...); }
    template <typename... A> void fee_tiersAsyncResult(A&&... a) { calls->hold("uniswap_backend.fee_tiers", std::forward<A>(a)...); }
    template <typename... A> void catalogueAsyncResult(A&&... a) { calls->hold("uniswap_backend.catalogue", std::forward<A>(a)...); }
    template <typename... A> void quoteAsyncResult(A&&... a) { calls->hold("uniswap_backend.quote", std::forward<A>(a)...); }
    template <typename... A> void swapAsyncResult(A&&... a) { calls->hold("uniswap_backend.swap", std::forward<A>(a)...); }
    template <typename... A> void swap_statusAsyncResult(A&&... a) { calls->hold("uniswap_backend.swap_status", std::forward<A>(a)...); }
    template <typename... A> void cancel_swapAsyncResult(A&&... a) { calls->hold("uniswap_backend.cancel_swap_async", std::forward<A>(a)...); }
    template <typename... A> void verdictAsyncResult(A&&... a) { calls->hold("uniswap_backend.verdict", std::forward<A>(a)...); }
};

struct Intents {
    Calls* calls = nullptr;
    template <typename... A> bool onSettled(A&&...) { return true; }
    template <typename F> bool onSubscriptionStatus(F f) { calls->subscription = f; return true; }
    template <typename... A> void requestAsyncResult(A&&... a) { calls->hold("intents_module.request", std::forward<A>(a)...); }
    template <typename... A> void resultAsyncResult(A&&... a) { calls->hold("intents_module.result", std::forward<A>(a)...); }
    template <typename... A> void cancelAsyncResult(A&&... a) { calls->hold("intents_module.cancel", std::forward<A>(a)...); }
};

struct LogosModules {
    Calls calls;
    UniswapBackend uniswap_backend{&calls};

    Intents bind_intents(const QString&) { return Intents{&calls}; }
};
