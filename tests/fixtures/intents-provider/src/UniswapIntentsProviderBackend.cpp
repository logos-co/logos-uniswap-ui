#include "UniswapIntentsProviderBackend.h"

#include "logos_sdk.h"

#include <QJsonDocument>
#include <QJsonObject>
#include <QTimer>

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
    // Answered after this call returns: intents_module takes the delivery first.
    QTimer::singleShot(0, this, [this, dispatch, answer] {
        if (!isContextReady()) return;
        modules().bind_intents(kIntents).respondAsync(dispatch, answer.first, QStringLiteral("{}"),
            answer.first ? QString() : answer.second, [](QString) {}, Timeout(kCallMs));
    });
    return QStringLiteral("{\"ok\":true}");
}
