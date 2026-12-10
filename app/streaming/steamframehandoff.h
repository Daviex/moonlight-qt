#pragma once
#include <QByteArray>
#include <QString>

class NvApp;
class NvComputer;
class QProcess;
class StreamingPreferences;

namespace SteamFrameHandoff {
bool startupMenuMatches(const QByteArray& events, const QByteArray& appId);
void dismissStartupMenu(QProcess& player);
void pauseWifiScans(QProcess& player, const QString& socketPath = QStringLiteral("/run/moonlight-frame-bgscan.sock"));
bool isEnabled();
void configureLauncherGamepad();
bool prepare(QProcess& process, const QString& profileId, const NvComputer& computer, const NvApp& app,
             const StreamingPreferences& preferences, QString& error);
}
