#include "UniswapIntentsProviderBackend.h"

#include "logos_sdk.h"

#include <QJsonDocument>
#include <QJsonObject>
#include <QTimer>

#include <utility>

namespace {
const QString kIntents = QStringLiteral("intents_module");
constexpr int kCallMs = 10000;
}

void UniswapIntentsProviderBackend::setAnswer(QString intent, bool ok, QString error) {
    m_answers.insert(intent, qMakePair(ok, error));
}

QString UniswapIntentsProviderBackend::deliver(const QString& dispatch, const QString& intent,
                                               const QString& paramsJson, const QString& requester) {
    const QJsonObject last{{QStringLiteral("intent"), intent},
                           {QStringLiteral("params"), QJsonDocument::fromJson(paramsJson.toUtf8()).object()},
                           {QStringLiteral("requester"), requester}};
    setLastJson(QString::fromUtf8(QJsonDocument(last).toJson(QJsonDocument::Compact)));
    setDelivered(delivered() + 1);
    const QPair<bool, QString> answer = m_answers.value(intent, qMakePair(true, QString()));
    if (!answer.first && answer.second == QLatin1String("hold")) {
        m_held << dispatch;
        setHeld(m_held.size());
        return QStringLiteral("{\"ok\":true}");
    }
    // Answered after this call returns: intents_module takes the delivery first.
    QTimer::singleShot(0, this, [this, dispatch, answer] { respond(dispatch, answer.first, answer.second); });
    return QStringLiteral("{\"ok\":true}");
}

void UniswapIntentsProviderBackend::answerHeld(bool ok, QString error) {
    const QStringList held = std::exchange(m_held, {});
    setHeld(0);
    for (const QString& dispatch : held) respond(dispatch, ok, error);
}

void UniswapIntentsProviderBackend::respond(const QString& dispatch, bool ok, const QString& error) {
    if (!isContextReady()) return;
    modules().bind_intents(kIntents).respondAsync(dispatch, ok, QStringLiteral("{}"), ok ? QString() : error,
        [this](QString reply) {
            const bool taken = QJsonDocument::fromJson(reply.toUtf8()).object().value(QStringLiteral("ok")).toBool();
            setLastRespond(taken ? QStringLiteral("taken") : QStringLiteral("refused"));
            setResponds(responds() + 1);
        },
        Timeout(kCallMs));
}
