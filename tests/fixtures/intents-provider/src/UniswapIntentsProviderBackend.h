#pragma once

#include "logos_module_context.h"
#include "rep_UniswapIntentsProvider_source.h"

#include <QHash>
#include <QPair>
#include <QString>
#include <QStringList>

// Provides the intents uniswap_ui asks for and answers each delivery as setAnswer() said,
// ok by default, after taking it.
class UniswapIntentsProviderBackend : public UniswapIntentsProviderSimpleSource,
                                      public LogosModuleContext {
    Q_OBJECT
public:
    explicit UniswapIntentsProviderBackend(QObject* parent = nullptr)
        : UniswapIntentsProviderSimpleSource(parent) {}

    void setAnswer(QString intent, bool ok, QString error) override;
    void answerHeld(bool ok, QString error) override;

    // intents_module's delivery; the generated glue lets no one else call it.
    QString deliver(const QString& dispatch, const QString& intent, const QString& paramsJson,
                    const QString& requester);

private:
    void respond(const QString& dispatch, bool ok, const QString& error);

    QHash<QString, QPair<bool, QString>> m_answers;
    QStringList m_held;
};
