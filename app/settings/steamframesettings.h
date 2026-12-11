#pragma once

#include <QHash>
#include <QObject>
#include <QStringList>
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
    Q_INVOKABLE bool resetValues(const QStringList& keys);

signals:
    void settingsChanged();
    void wifiScanServiceAvailableChanged();

private:
    // Key the read-only index by actual bytes. A profile switch or a native
    // player writeback can change them without going through this editor.
    mutable QByteArray m_IndexedIni;
    mutable QHash<QByteArray, QByteArray> m_Values;
    bool m_WifiScanServiceAvailable = false;
    bool edit(const QString& key, const QByteArray& value);
};
