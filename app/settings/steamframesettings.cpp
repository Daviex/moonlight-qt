#include "steamframesettings.h"
#include "streamingpreferences.h"
#include "backend/profilemanager.h"

#include <QFileInfo>
#include <QRegularExpression>
#include <QSettings>
#include <QSet>

namespace {
const QRegularExpression settingPath(QStringLiteral("\\A[a-z0-9_]+/[a-z0-9_]+\\z"));

template<typename Callback>
void scanIni(const QList<QByteArray>& lines, Callback visit)
{
    QByteArray section;
    for (int i = 0; i < lines.size(); ++i) {
        auto line = lines.at(i).trimmed();
        if (!i && line.startsWith("\xef\xbb\xbf")) line = line.mid(3).trimmed();
        if (line.startsWith('[')) {
            const int end = line.indexOf(']');
            if (end > 0) {
                section = line.mid(1, end - 1).trimmed().toLower();
                continue;
            }
        }
        if (section.isEmpty() || section.contains('.')) continue; // player-owned per-game layouts
        const int equals = line.indexOf('=');
        if (equals > 0) visit(i, section + '/' + line.left(equals).trimmed().toLower(), line.mid(equals + 1));
    }
}

// The player owns this format. Preserve its comments, unknown fields and
// [screen.<hash>] layouts and [screen.look.<hash>] picture settings instead
// of round-tripping them through Qt's INI codec.
struct Entry {
    QList<QByteArray> lines;
    QList<int> matches;
    int insertAt = -1;

    Entry(const QByteArray& ini, const QString& path) : lines(ini.split('\n'))
    {
        const auto section = path.section('/', 0, 0).toLatin1();
        const auto key = path.section('/', 1).toLatin1();
        bool selected = false;
        for (int i = 0; i < lines.size(); ++i) {
            auto line = lines.at(i).trimmed();
            if (!i && line.startsWith("\xef\xbb\xbf")) line = line.mid(3).trimmed();
            const int end = line.indexOf(']');
            if (line.startsWith('[') && end > 0) {
                selected = line.mid(1, end - 1).trimmed().toLower() == section;
                if (selected) insertAt = i + 1;
            }
            else if (selected && line.contains('=') &&
                     line.left(line.indexOf('=')).trimmed().toLower() == key) {
                matches.append(i);
            }
        }
    }
    QByteArray replace(const QString& path, const QByteArray& row)
    {
        if (!row.isEmpty() && !matches.isEmpty()) {
            lines[matches.takeLast()] = row;
        }
        else if (!row.isEmpty()) {
            if (insertAt < 0) {
                if (!lines.last().isEmpty()) lines.append(QByteArray());
                insertAt = lines.size() - 1;
                lines.insert(insertAt++, "[" + path.section('/', 0, 0).toLatin1() + "]");
            }
            lines.insert(insertAt, row);
        }
        while (!matches.isEmpty()) lines.removeAt(matches.takeLast());
        return lines.join('\n');
    }
};
}

void SteamFrameSettings::refreshWifiScanService()
{
    const bool available = QFileInfo::exists(QStringLiteral("/run/moonlight-frame-bgscan.sock"));
    if (available != m_WifiScanServiceAvailable) {
        m_WifiScanServiceAvailable = available;
        emit wifiScanServiceAvailableChanged();
    }
}

QVariantMap SteamFrameSettings::gameControls(const StreamingPreferences& prefs)
{
    QVariantMap controls;
    auto choice = [&](const QString& key, int value, const QStringList& tokens) {
        if (value >= 0 && value < tokens.size()) controls.insert(key, tokens.at(value));
    };
    if (prefs.xrRumble >= 0 && prefs.xrRumble <= 100)
        controls.insert("vr/rumble_intensity", prefs.xrRumble);
    choice("vr/rumble_mix", prefs.xrRumbleMix, {"both", "split"});
    choice("vr/pad_grip", prefs.xrGrip, {"bumpers", "none", "stick_clicks"});
    choice("vr/pad_gyro", prefs.xrGyro, {"off", "controller", "head"});
    choice("vr/pad_gyro_ratchet", prefs.xrGyroRatchet, {"always", "stick_touch"});
    return controls;
}

QByteArray SteamFrameSettings::withControls(QByteArray ini, const QVariantMap& controls,
                                           const QByteArray* restoreFrom)
{
    // A session can rewrite the whole file. Restore only the fields shadowed
    // by this game, preserving unrelated profile and screen layout updates.
    for (auto it = controls.cbegin(); it != controls.cend(); ++it) {
        QByteArray row;
        if (restoreFrom) {
            const Entry original(*restoreFrom, it.key());
            if (!original.matches.isEmpty()) row = original.lines.at(original.matches.last());
        }
        else row = it.key().section('/', 1).toLatin1() + " = " + it.value().toByteArray();
        ini = Entry(ini, it.key()).replace(it.key(), row);
    }
    return ini;
}

void SteamFrameSettings::readDiagnostic(QVariantMap& summary, const QByteArray& line)
{
    // Never retain raw player output, addresses, eye coordinates or free text.
    // Only the fields defined by the bundled XR player can reach the profile.
    if (line.size() > 40 || !line.startsWith("MLXR_DIAG ")) return;
    const auto fields = line.split(' ');
    if (fields.size() != 3) return;
    const auto key = fields.at(1);
    bool ok = false;
    const int value = fields.at(2).toInt(&ok);
    if (!ok || value < 0) return;
    if ((key == "uplink" && value <= 3) || (key == "fdm" && value <= 2) || (key == "gaze" && value == 1) ||
        (key == "path" && value <= 4) || (key == "fps" && value >= 1 && value <= 144) ||
        key == "fec_events" || key == "rfi_drops" ||
        ((key == "rtt_mean" || key == "display_ms") && value >= 1 && value <= 60000) ||
        (key == "bitrate" && value >= 500 && value <= 500000) ||
        ((key == "width" || key == "height" || key == "eye_width" || key == "eye_height") &&
         value >= 1 && value <= 16384)) {
        summary.insert(QString::fromLatin1(key), value);
    }
}

void SteamFrameSettings::saveDiagnostics(const QString& profileId, const QVariantMap& summary)
{
    if (profileId.isEmpty() || profileId != ProfileManager::activeProfileId()) return;
    QSettings settings;
    ProfileManager::beginProfileSettings(settings, profileId);
    settings.setValue("steamFrameXR/lastStream", summary);
}

QVariant SteamFrameSettings::getValue(const QString& key, const QVariant& fallback) const
{
    if (!ProfileManager::hasActiveProfile()) return fallback;
    QSettings settings;
    ProfileManager::beginProfileSettings(settings);
    if (key == "diagnostics/last_stream") return settings.value("steamFrameXR/lastStream", fallback);
    // Launcher choices become command-line arguments. Keep them outside the
    // player-owned INI, which may be rewritten when a session ends.
    if (key.startsWith("launcher/")) {
        const auto stored = settings.value("steamFrameXR/" + key, fallback);
        if (fallback.userType() == QMetaType::Bool) return stored.toBool();
        return stored.toString();
    }
    const auto ini = settings.value(configKey).toByteArray();
    if (m_IndexedIni != ini) {
        m_Values.clear();
        scanIni(ini.split('\n'), [this](int, const QByteArray& path, const QByteArray& raw) {
            m_Values.insert(path, raw.trimmed().toLower()); // last occurrence wins
        });
        m_IndexedIni = ini;
    }
    const auto found = m_Values.constFind(key.toLatin1());
    const bool present = found != m_Values.cend();
    auto value = present ? found.value() : QByteArray();
    if (value.size() >= 2 && value.startsWith('"') && value.endsWith('"'))
        value = value.mid(1, value.size() - 2);
    // The player consults the legacy switch for Auto, even if the
    // environment key is absent. Show the effective choice in this case.
    if (key == "vr/environment" && (!present || value == "auto") &&
        getValue("vr/passthrough", false).toBool()) return QStringLiteral("passthrough");
    if (!present) return fallback;
    // Match the native reader before a 1.4 profile has been opened and
    // rewritten by the 1.6 player. Its saved numeric indices are legacy too.
    if (key == "vr/depth_source") {
        if (value == "midas") return QStringLiteral("zipdepth");
        if (value == "zipdepth-int8") return QStringLiteral("zipdepth-light");
        static const QStringList legacy = {"zipdepth", "zipdepth", "off", "flat", "ramp",
                                           "blob", "eyetest", "shifttest", "zipdepth-light"};
        bool ok;
        const int index = value.toInt(&ok);
        if (ok && index >= 0 && index < legacy.size()) return legacy.at(index);
    }
    if (fallback.userType() == QMetaType::Bool) {
        if (value == "true" || value == "on" || value == "yes" || value == "1" || value == "y") return true;
        if (value == "false" || value == "off" || value == "no" || value == "0" || value == "n") return false;
        return fallback;
    }
    if (fallback.userType() == QMetaType::QString) return QString::fromUtf8(value);
    bool ok;
    const int number = value.toInt(&ok);
    return ok ? QVariant(number) : fallback;
}

bool SteamFrameSettings::setValue(const QString& key, const QVariant& value)
{
    static const QRegularExpression token(QStringLiteral("\\A[a-zA-Z0-9_.+-]{1,80}\\z"));
    const auto text = value.toString();
    if (key == "screen/shape") {
        static const QStringList shapes = {"auto", "4:3", "16:10", "16:9", "21:9", "32:9"};
        return shapes.contains(text) && edit(key, text.toLatin1());
    }
    return token.match(text).hasMatch() && edit(key, text.toLatin1());
}

bool SteamFrameSettings::resetValue(const QString& key)
{
    return resetValues({key});
}

bool SteamFrameSettings::resetValues(const QStringList& keys)
{
    if (!ProfileManager::hasActiveProfile()) return false;
    QSet<QByteArray> native;
    for (const auto& key : keys) {
        if (!settingPath.match(key).hasMatch()) return false;
        if (!key.startsWith("launcher/")) native.insert(key.toLatin1());
    }
    if (native.contains("vr/environment")) native.insert("vr/passthrough");
    if (native.contains("screen/width_cm")) {
        native.insert("screen/size_cm");
        native.insert("screen/size_shape");
    }
    QSettings settings;
    ProfileManager::beginProfileSettings(settings);
    bool changed = false;
    for (const auto& key : keys) {
        if (!key.startsWith("launcher/")) continue;
        const auto path = "steamFrameXR/" + key;
        if (settings.contains(path)) {
            settings.remove(path);
            changed = true;
        }
    }
    if (!native.isEmpty()) {
        auto lines = settings.value(configKey).toByteArray().split('\n');
        QList<int> removed;
        scanIni(lines, [&](int i, const QByteArray& path, const QByteArray&) {
            if (native.contains(path)) removed.append(i);
        });
        if (!removed.isEmpty()) {
            while (!removed.isEmpty()) lines.removeAt(removed.takeLast());
            settings.setValue(configKey, lines.join('\n'));
            changed = true;
        }
    }
    if (!changed) return true;
    settings.sync();
    if (settings.status() != QSettings::NoError) return false;
    emit settingsChanged();
    return true;
}

bool SteamFrameSettings::edit(const QString& key, const QByteArray& value)
{
    if (!ProfileManager::hasActiveProfile() || !settingPath.match(key).hasMatch()) return false;
    QSettings settings;
    ProfileManager::beginProfileSettings(settings);
    if (key.startsWith("launcher/")) {
        const auto path = "steamFrameXR/" + key;
        if (settings.value(path).toByteArray() == value) return true;
        settings.setValue(path, QString::fromLatin1(value));
        settings.sync();
        if (settings.status() != QSettings::NoError) return false;
        emit settingsChanged();
        return true;
    }
    const auto original = settings.value(configKey).toByteArray();
    const auto row = key.section('/', 1).toLatin1() + " = " + value;
    auto updated = Entry(original, key).replace(key, row);
    if (key == "vr/environment") {
        // The native player also writes a legacy switch. Do not let a
        // previous explicit Passthrough selection take priority over Auto.
        updated = Entry(updated, "vr/passthrough").replace("vr/passthrough", {});
    }
    if (original == updated) return true;
    settings.setValue(configKey, updated);
    settings.sync();
    if (settings.status() != QSettings::NoError) return false;
    emit settingsChanged();
    return true;
}
