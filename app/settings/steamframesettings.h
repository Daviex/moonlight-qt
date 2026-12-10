#pragma once

#include <QObject>
#include <QVariant>

class StreamingPreferences;

class SteamFrameSettings : public QObject
{
    Q_OBJECT
    Q_PROPERTY(bool depthAvailable READ depthAvailable CONSTANT)
    Q_PROPERTY(bool wifiScanServiceAvailable READ wifiScanServiceAvailable NOTIFY wifiScanServiceAvailableChanged)

public:
    static constexpr const char* configKey = "steamFrameXR/configIni";
    static void readDiagnostic(QVariantMap& summary, const QByteArray& line);
    static void saveDiagnostics(const QString& profileId, const QVariantMap& summary);
    static QVariantMap gameControls(const StreamingPreferences& prefs);
    static QByteArray withControls(QByteArray ini, const QVariantMap& controls,
                                   const QByteArray* restoreFrom = nullptr);
    bool depthAvailable() const {
#ifdef HAVE_STEAM_FRAME_DEPTH
        return true;
#else
        return false;
#endif
    }
    bool wifiScanServiceAvailable() const { return m_WifiScanServiceAvailable; }
    Q_INVOKABLE void refreshWifiScanService();
    Q_INVOKABLE QVariant getValue(const QString& key, const QVariant& fallback) const;
    Q_INVOKABLE bool setValue(const QString& key, const QVariant& value);
    Q_INVOKABLE bool resetValue(const QString& key);

signals:
    void settingsChanged();
    void wifiScanServiceAvailableChanged();

private:
    bool m_WifiScanServiceAvailable = false;
    bool edit(const QString& key, const QByteArray& value);
};
