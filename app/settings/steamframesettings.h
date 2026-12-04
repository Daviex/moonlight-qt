#pragma once

#include <QObject>
#include <QVariant>

class SteamFrameSettings : public QObject
{
    Q_OBJECT
    Q_PROPERTY(bool depthAvailable READ depthAvailable CONSTANT)

public:
    static constexpr const char* configKey = "steamFrameXR/configIni";
    bool depthAvailable() const { return false; }
    Q_INVOKABLE QVariant getValue(const QString& key, const QVariant& fallback) const;
    Q_INVOKABLE bool setValue(const QString& key, const QVariant& value);
    Q_INVOKABLE bool resetValue(const QString& key);

signals:
    void settingsChanged();

private:
    bool edit(const QString& key, const QByteArray& value);
};
