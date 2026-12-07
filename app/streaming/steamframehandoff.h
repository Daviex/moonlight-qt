#pragma once
#include <QByteArray>

class NvApp;
class NvComputer;
class QProcess;
class QString;
class StreamingPreferences;

namespace SteamFrameHandoff {
bool startupMenuMatches(const QByteArray& events, const QByteArray& appId);
void dismissStartupMenu(QProcess& player);
bool isEnabled();
void configureLauncherGamepad();
bool prepare(QProcess& process, const QString& profileId, const NvComputer& computer, const NvApp& app,
             const StreamingPreferences& preferences, QString& error);
}
