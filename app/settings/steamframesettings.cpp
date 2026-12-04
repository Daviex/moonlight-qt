#include "steamframesettings.h"
#include "backend/profilemanager.h"

#include <QRegularExpression>
#include <QSettings>

namespace {
// The player owns this format. Preserve its comments, unknown fields and
// [screen.<hash>] layouts instead of round-tripping it through Qt's INI codec.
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
};
}

QVariant SteamFrameSettings::getValue(const QString& key, const QVariant& fallback) const
{
    if (!ProfileManager::hasActiveProfile()) return fallback;
    QSettings settings;
    ProfileManager::beginProfileSettings(settings);
    Entry entry(settings.value(configKey).toByteArray(), key);
    if (entry.matches.isEmpty()) return fallback;
    const auto& line = entry.lines.at(entry.matches.last());
    auto value = line.mid(line.indexOf('=') + 1).trimmed().toLower();
    if (value.size() >= 2 && value.startsWith('"') && value.endsWith('"'))
        value = value.mid(1, value.size() - 2);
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
    return token.match(text).hasMatch() && edit(key, text.toLatin1());
}

bool SteamFrameSettings::resetValue(const QString& key)
{
    return edit(key, {});
}

bool SteamFrameSettings::edit(const QString& key, const QByteArray& value)
{
    static const QRegularExpression path(QStringLiteral("\\A[a-z0-9_]+/[a-z0-9_]+\\z"));
    if (!ProfileManager::hasActiveProfile() || !path.match(key).hasMatch()) return false;
    QSettings settings;
    ProfileManager::beginProfileSettings(settings);
    const auto original = settings.value(configKey).toByteArray();
    Entry entry(original, key);
    if (value.isEmpty() && entry.matches.isEmpty()) return true;
    const auto row = key.section('/', 1).toLatin1() + " = " + value;
    if (!value.isEmpty() && !entry.matches.isEmpty()) {
        entry.lines[entry.matches.takeLast()] = row;
    }
    else if (!value.isEmpty()) {
        if (entry.insertAt < 0) {
            if (!entry.lines.last().isEmpty()) entry.lines.append(QByteArray());
            entry.insertAt = entry.lines.size() - 1;
            entry.lines.insert(entry.insertAt++, "[" + key.section('/', 0, 0).toLatin1() + "]");
        }
        entry.lines.insert(entry.insertAt, row);
    }
    while (!entry.matches.isEmpty()) entry.lines.removeAt(entry.matches.takeLast());
    const auto updated = entry.lines.join('\n');
    if (original == updated) return true;
    settings.setValue(configKey, updated);
    settings.sync();
    if (settings.status() != QSettings::NoError) return false;
    emit settingsChanged();
    return true;
}
