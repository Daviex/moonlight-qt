#include "steamframehandoff.h"
#include "backend/identitymanager.h"
#include "backend/nvcomputer.h"
#include "backend/profilemanager.h"
#include "settings/streamingpreferences.h"
#include "settings/steamframesettings.h"

#include <QCoreApplication>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonDocument>
#include <QJsonObject>
#include <QLocalSocket>
#include <QProcess>
#include <QTimer>
#include <QRegularExpression>
#include <QSaveFile>
#include <QSettings>
#include <QStandardPaths>
#include <QTemporaryDir>
#include <QUrl>

#include <memory>

#if defined(Q_OS_LINUX) && !defined(Q_OS_ANDROID) && QT_VERSION >= QT_VERSION_CHECK(6, 0, 0)
#include <signal.h>
#include <sys/prctl.h>
#include <unistd.h>
#endif

namespace {
constexpr auto xrSettingsKey = SteamFrameSettings::configKey;
const char steamVirtualGamepadEnv[] = "SDL_GAMECONTROLLER_ALLOW_STEAM_VIRTUAL_GAMEPAD";
bool launcherEnabledSteamVirtualGamepad = false;

QString tr(const char* message)
{
    return QCoreApplication::translate("SteamFrameHandoff", message);
}

bool writePrivateFile(const QDir& dir, const QString& name, const QByteArray& data)
{
    // All files are new inside the launcher's private QTemporaryDir.
    QFile file(dir.filePath(name));
    return file.open(QIODevice::WriteOnly | QIODevice::NewOnly) &&
           file.setPermissions(QFile::ReadOwner | QFile::WriteOwner) &&
           file.write(data) == data.size() && file.flush();
}

bool writeHost(const QDir& dir, const NvComputer& computer, QString& uuid, QString& name, QString& error)
{
    QReadLocker lock(&computer.lock);
    uuid = computer.uuid;
    // The native hosts.ini parser uses a 64-byte section ID and a 128-byte address.
    static const QRegularExpression hostId(QStringLiteral("\\A[A-Za-z0-9_{}-]{1,63}\\z"));
    if (!hostId.match(uuid).hasMatch() || computer.serverCert.isNull()) {
        error = tr("Pair this PC with the active profile before starting the Steam Frame player.");
        return false;
    }

    QStringList addresses;
    quint16 httpPort = 0;
    for (const NvAddress& candidate : {computer.activeAddress, computer.manualAddress, computer.localAddress,
                                       computer.remoteAddress, computer.ipv6Address}) {
        QString address = candidate.address();
        if (address.startsWith('[') && address.endsWith(']')) address = address.mid(1, address.size() - 2);
        if (address.isEmpty() || address.toUtf8().size() >= 128 || addresses.contains(address) ||
                address.contains('\r') || address.contains('\n') || address.contains(',') || address.contains(QChar::Null)) continue;
        const quint16 port = candidate.port() ? candidate.port() : DEFAULT_HTTP_PORT;
        // The player stores one port for every address of a host.
        if (addresses.isEmpty()) httpPort = port;
        if (port == httpPort) addresses.append(address);
    }
    if (addresses.isEmpty()) {
        error = tr("The selected PC has no usable address for the Steam Frame player.");
        return false;
    }

    name = computer.name;
    name.replace('\r', ' ').replace('\n', ' ').remove(QChar::Null);
    // The host record has 128 bytes including its terminator. Keep the
    // first-frame identity identical to the one read back from hosts.ini.
    auto encoded = name.trimmed().toUtf8();
    if (encoded.size() > 127) {
        int end = 127;
        while ((encoded.at(end) & 0xc0) == 0x80) --end;
        encoded.truncate(end);
    }
    name = QString::fromUtf8(encoded).trimmed();
    if (name.isEmpty()) name = uuid;
    const auto primary = addresses.takeFirst().toUtf8();
    QByteArray host = "[" + uuid.toLatin1() + "]\nname = " + name.toUtf8() + "\naddress = " + primary + "\n";
    // Avoid truncating an individual alternate address in the player's 256-byte array.
    QByteArray extras;
    for (const auto& address : addresses) {
        const auto next = address.toUtf8();
        if (extras.size() + next.size() + 1 >= 256) continue;
        if (!extras.isEmpty()) extras += ',';
        extras += next;
    }
    if (!extras.isEmpty()) host += "extra_addresses = " + extras + "\n";
    if (computer.macAddress.size() == 6) host += "mac = " + computer.macAddress.toHex(':') + "\n";
    host += "http_port = " + QByteArray::number(httpPort) + "\nhttps_port = " +
            QByteArray::number(computer.activeHttpsPort ? computer.activeHttpsPort : DEFAULT_HTTPS_PORT) + "\ncert = server.pem\n";
    const auto cert = computer.serverCert.toPem();
    lock.unlock();
    return writePrivateFile(dir, "server.pem", cert) && writePrivateFile(dir, "hosts.ini", host);
}

QDir playerProfile(const QString& profileId)
{
    const QDir base(QStandardPaths::writableLocation(QStandardPaths::GenericConfigLocation) + "/moonlight-xr");
    return QDir(base.filePath("profiles/" + QString::fromLatin1(QUrl::toPercentEncoding(profileId, {}, "."))));
}

bool readPlayerFile(const QString& path, QByteArray& data)
{
    QFile source(path);
    if (!QFileInfo(source).isFile() || !source.open(QIODevice::ReadOnly)) return false;
    data = source.read(1024 * 1024 + 1);
    return source.error() == QFileDevice::NoError && data.size() <= 1024 * 1024;
}

struct PlayerFile {
    QString name;
    QByteArray data;
    bool profileOverride;
};

// Keep the native format. Each writer publishes a complete file by rename.
// The three native limits are 256 stream records, 64 apps and 2047 network bytes.
bool validHistory(const QString& name, const QByteArray& data)
{
    if (data.size() > 65536 || data.contains('\0') || !data.endsWith('\n')) return false;
    if (name == "session-history.txt")
        return data.startsWith("# Moonlight XR: the last streams") && data.count('\n') <= 258;
    if (name == "host-apps.ini")
        return data.startsWith("# Moonlight XR for Frame: what each PC did") && data.count('\n') <= 66;
    return name == "netpath-history.ini" && data.size() < 2048 &&
           data.startsWith("# Moonlight XR: how the last stream went");
}

bool copyPlayerFiles(const QDir& session, const QString& profileId, QList<PlayerFile>& files)
{
    const QDir profile = playerProfile(profileId);
    const QDir base(QStandardPaths::writableLocation(QStandardPaths::GenericConfigLocation) + "/moonlight-xr");
    for (const auto& name : {QStringLiteral("bindings.ini"), QStringLiteral("macros.ini"),
                             QStringLiteral("session-history.txt"), QStringLiteral("netpath-history.ini"),
                             QStringLiteral("host-apps.ini")}) {
        const bool controller = name == "bindings.ini" || name == "macros.ini";
        const bool local = profile.exists(name);
        const auto path = local || !controller ? profile.filePath(name) : base.filePath(name);
        QByteArray data;
        if (QFileInfo::exists(path)) {
            if (!readPlayerFile(path, data)) {
                if (controller) return false;
                continue; // optional history cannot prevent a launch
            }
            if (!controller && (QFileInfo(path).isSymLink() || !validHistory(name, data))) continue;
            if (!writePrivateFile(session, name, data)) return false;
        }
        if (name != "bindings.ini") files.append(PlayerFile{name, data, local});
    }
    return true;
}

void savePlayerFile(const QDir& session, const QString& profileId, const PlayerFile& previous)
{
    // The player publishes these files atomically. Editing shared macros
    // creates a profile override, never a change to other users.
    if (ProfileManager::activeProfileId() != profileId) return;
    const auto path = session.filePath(previous.name);
    QByteArray edited;
    if (QFileInfo(path).isSymLink() || !readPlayerFile(path, edited)) return;
    if (previous.name == "macros.ini") {
        if (edited.size() > 65536 || edited.contains('\0')) return;
    }
    else if (!validHistory(previous.name, edited)) return;
    if (edited == previous.data) return;
    const auto profile = playerProfile(profileId);
    const auto dest = profile.filePath(previous.name);
    QByteArray current;
    if (QFileInfo(dest).isSymLink() || QFileInfo::exists(dest) != previous.profileOverride ||
        (previous.profileOverride && (!readPlayerFile(dest, current) || current != previous.data))) {
        qWarning() << "Keeping external changes to Steam Frame file" << previous.name;
        return;
    }
    QSaveFile file(dest);
    if (!profile.mkpath(".") || !file.open(QIODevice::WriteOnly) ||
        !file.setPermissions(QFile::ReadOwner | QFile::WriteOwner) ||
        file.write(edited) != edited.size() || !file.commit()) {
        qWarning() << "Cannot save Steam Frame file" << previous.name << file.errorString();
    }
}

void savePlayerSettings(const QDir& dir, const QString& profileId, const QByteArray& previous,
                        const QVariantMap& controls, QProcess::ExitStatus status)
{
    // The player keeps its screen size, position, and room preferences in config.ini.
    // Pairing keys belong to this launch and are removed together.
    if (ProfileManager::activeProfileId() != profileId) return;
    QFile file(dir.filePath("config.ini"));
    if (!QFileInfo(file).isFile() || QFileInfo(file).isSymLink()) return;
    if (!file.open(QIODevice::ReadOnly) || file.size() <= 0 || file.size() > 1024 * 1024) return;
    const auto player = file.readAll();
    if (file.error() != QFileDevice::NoError || player == SteamFrameSettings::withControls(previous, controls)) return;
    // settings_save publishes config.ini with an atomic rename. On forced
    // shutdown keep only a published native file, never an unfinished .tmp.
    if (status == QProcess::CrashExit &&
        (!player.startsWith("# Moonlight XR Native settings.\n") || !player.endsWith('\n') ||
         !player.contains("\n[screen]\n") || !player.contains("\n[display]\n") ||
         !player.contains("\n[vr]\n") || player.contains('\0'))) return;
    const auto updated = SteamFrameSettings::withControls(player, controls, &previous);
    if (updated == previous) return;
    QSettings settings;
    ProfileManager::beginProfileSettings(settings, profileId);
    if (settings.value(xrSettingsKey).toByteArray() == previous) settings.setValue(xrSettingsKey, updated);
}
}

static QString dashboardLog()
{
    return QDir::home().filePath(".steam/steam/logs/vrwebhelper_systemui.txt");
}

bool SteamFrameHandoff::startupMenuMatches(const QByteArray& events, const QByteArray& appId)
{
    bool valid = false;
    const auto id = appId.toUInt(&valid);
    if (!valid || !id || QByteArray::number(id) != appId) return false;

    // Only the latest request counts. Steam logs the original request followed
    // by a second, normalized JSON object on the same line.
    const QByteArray prefix("| [DashboardRequest] Normalize ");
    const auto pos = events.lastIndexOf(prefix);
    if (pos < 0) return false;
    const auto start = pos + prefix.size();
    const auto end = events.indexOf('\n', start);
    if (end < 0) return false;
    auto json = events.mid(start, end - start);
    const auto separator = json.indexOf("} {");
    if (separator >= 0) json.truncate(separator + 1);
    const auto request = QJsonDocument::fromJson(json).object();
    return request.value("dashboard_visibility_action").toInt() == 2 &&
           request.value("reason").toString() == "SetDockLocation" &&
           request.value("target").toObject().value("overlay_key").toString() ==
               QStringLiteral("valve.steam.desktopgame.%1").arg(id);
}

void SteamFrameHandoff::dismissStartupMenu(QProcess& player)
{
    const auto offset = player.property("startupDashboardOffset");
    player.setProperty("startupDashboardOffset", QVariant());
    if (!offset.isValid() || player.state() != QProcess::Running) return;
    QFile log(dashboardLog());
    if (!log.open(QIODevice::ReadOnly) || !log.seek(offset.toLongLong())) return;
    constexpr int limit = 128 * 1024;
    const auto events = log.read(limit + 1);
    if (events.size() > limit || !startupMenuMatches(events, qgetenv("SteamAppId"))) return;

    auto* command = new QProcess(&player);
    auto env = QProcessEnvironment::systemEnvironment();
    env.remove("LD_PRELOAD");
    env.remove("LD_LIBRARY_PATH");
    command->setProcessEnvironment(env);
    QObject::connect(command, &QProcess::errorOccurred, command, [command](QProcess::ProcessError error) {
        qWarning() << "Steam Frame dashboard helper error:" << error;
        if (error == QProcess::FailedToStart) command->deleteLater();
    });
    QObject::connect(command, qOverload<int, QProcess::ExitStatus>(&QProcess::finished), command,
                     [command](int code, QProcess::ExitStatus status) {
        const auto result = command->readAllStandardOutput().trimmed();
        if (status == QProcess::NormalExit && code == 0 &&
            (result == "1" || result == "0" || result == "-1"))
            qInfo() << "Steam Frame startup dashboard:" << (result == "1" ? "hidden" :
                result == "0" ? "already closed or expired" : "still visible");
        else
            qWarning() << "Steam Frame dashboard helper failed:" << status << code;
        command->deleteLater();
    });
    QTimer::singleShot(1500, command, &QProcess::kill);
    // Use the same local Steam API as the native Frame launcher's screen helper.
    // Never interpolate host data. Bound the async visibility check so a late
    // response cannot dismiss a different menu, and only observe after hiding.
    const QString script = QStringLiteral(R"JS((async () => {
        const overlay = SteamClient.OpenVR.VROverlay;
        const start = performance.now();
        if (!await overlay.IsDashboardVisible() || performance.now() - start > 300) return 0;
        await overlay.HideDashboard();
        await new Promise(resolve => setTimeout(resolve, 250));
        return await overlay.IsDashboardVisible() ? -1 : 1;
    })())JS");
    command->start(QCoreApplication::applicationDirPath() + "/mlxr-frame-tools", {"cef", script});
}

bool SteamFrameHandoff::isEnabled()
{
#if defined(Q_OS_LINUX) && !defined(Q_OS_ANDROID)
    return qgetenv("MOONLIGHT_STEAM_FRAME_XR") == "1";
#else
    return false;
#endif
}

void SteamFrameHandoff::configureLauncherGamepad()
{
    // Gamescope presents the Frame controllers to the flat Qt UI as a Steam
    // virtual gamepad. SDL reads this process environment variable directly.
    if (isEnabled() && !qEnvironmentVariableIsSet(steamVirtualGamepadEnv)) {
        launcherEnabledSteamVirtualGamepad = qputenv(steamVirtualGamepadEnv, "1");
    }
}

void SteamFrameHandoff::pauseWifiScans(QProcess& player, const QString& socketPath)
{
    if (!player.property("pauseWifiScans").toBool() || player.state() != QProcess::Running) return;

    // The open connection leases the pause. The service restores roaming on
    // EOF, including when the launcher dies without running Qt cleanup.
    auto* socket = new QLocalSocket(&player);
    socket->setReadBufferSize(32);
    auto* timeout = new QTimer(socket);
    timeout->setSingleShot(true);
    QObject::connect(&player, qOverload<int, QProcess::ExitStatus>(&QProcess::finished),
                     socket, [socket, timeout] {
        timeout->stop();
        socket->abort();
    });
    QObject::connect(timeout, &QTimer::timeout, socket, [socket] {
        qWarning() << "Steam Frame Wi-Fi scan service timed out";
        socket->abort();
    });
    QObject::connect(socket, &QLocalSocket::connected, socket, [socket] {
        socket->write("pause\n");
    });
    QObject::connect(socket, &QLocalSocket::errorOccurred, socket, [timeout](QLocalSocket::LocalSocketError error) {
        timeout->stop();
        qWarning() << "Steam Frame Wi-Fi scan service error:" << error;
    });
    QObject::connect(socket, &QLocalSocket::readyRead, socket, [socket, timeout] {
        if (!socket->canReadLine() && socket->bytesAvailable() < socket->readBufferSize()) return;
        timeout->stop();
        const auto reply = socket->readAll();
        if (reply == "paused\n") {
            qInfo() << "Steam Frame background Wi-Fi scans paused";
            return;
        }
        if (reply == "unchanged\n") qInfo() << "Steam Frame Wi-Fi scans unchanged";
        else if (reply == "unavailable\n") qWarning() << "Steam Frame Wi-Fi scan control unavailable";
        else qWarning() << "Invalid Steam Frame Wi-Fi scan service reply";
        socket->abort();
    });
    timeout->start(10000);
    socket->connectToServer(socketPath);
}

bool SteamFrameHandoff::prepare(QProcess& process, const QString& profileId, const NvComputer& computer,
                                const NvApp& app, const StreamingPreferences& prefs, QString& error)
{
    if (!isEnabled() || profileId.isEmpty() || profileId != ProfileManager::activeProfileId() || app.id <= 0) {
        error = tr("The selected game and active profile are required to start a Steam Frame session.");
        return false;
    }
    const QDir bundle(QCoreApplication::applicationDirPath());
    const QFileInfo player(bundle.filePath("moonlight-xr"));
    if (!player.isFile() || !player.isExecutable()) {
        error = tr("The Steam Frame player is missing or not executable. Reinstall the ARM64 bundle.");
        return false;
    }
    const bool pyroWave = prefs.videoCodecConfig == StreamingPreferences::VCC_FORCE_PYROWAVE;
    if (prefs.enableHdr || prefs.enableYUV444 ||
            (prefs.videoCodecConfig != StreamingPreferences::VCC_AUTO &&
             prefs.videoCodecConfig != StreamingPreferences::VCC_FORCE_H264 &&
             prefs.videoCodecConfig != StreamingPreferences::VCC_FORCE_HEVC && !pyroWave)) {
        error = tr("For Steam Frame, turn off HDR and YUV 4:4:4 and select Automatic, H.264, HEVC or PyroWave.");
        return false;
    }
    if (pyroWave && (((prefs.width | prefs.height) & 1) ||
                     prefs.videoDecoderSelection == StreamingPreferences::VDS_FORCE_SOFTWARE)) {
        error = tr("PyroWave on Steam Frame requires even dimensions and GPU decoding. Select Automatic decoding.");
        return false;
    }
    if (prefs.width < 64 || prefs.width > 16384 || prefs.height < 64 || prefs.height > 16384) {
        error = tr("The Steam Frame player accepts stream dimensions from 64 to 16384 pixels per side.");
        return false;
    }
    if (prefs.fps < 1 || prefs.bitrateKbps < 500) {
        error = tr("Select a positive frame rate and a bitrate of at least 500 kbps for the Steam Frame player.");
        return false;
    }
    auto runtime = QStandardPaths::writableLocation(QStandardPaths::RuntimeLocation);
    if (runtime.isEmpty()) runtime = QDir::tempPath();
    auto state = std::make_shared<QTemporaryDir>(QDir(runtime).filePath("moonlight-frame-XXXXXX"));
    if (!state->isValid()) {
        error = tr("Cannot create the private Steam Frame session directory.");
        return false;
    }
    const QDir dir(state->path());
    QString uuid, hostName;
    error = tr("Cannot write the private Steam Frame session files.");
    if (!writeHost(dir, computer, uuid, hostName, error)) return false;
    auto* identity = IdentityManager::get();
    const auto uid = identity->getUniqueId();
    static const QRegularExpression uniqueId(QStringLiteral("\\A[0-9A-Fa-f]{1,16}\\z"));
    const auto cert = identity->getCertificate();
    const auto key = identity->getPrivateKey();
    if (!uniqueId.match(uid).hasMatch() || cert.isEmpty() || key.isEmpty()) {
        error = tr("The active Moonlight profile has no usable pairing identity.");
        return false;
    }
    if (!writePrivateFile(dir, "client.pem", cert) || !writePrivateFile(dir, "client.key", key) ||
            !writePrivateFile(dir, "uniqueid", uid.toLatin1() + '\n')) return false;
    QSettings settings;
    ProfileManager::beginProfileSettings(settings, profileId);
    const auto previous = settings.value(xrSettingsKey).toByteArray();
    const auto controls = SteamFrameSettings::gameControls(prefs);
    const auto sessionIni = SteamFrameSettings::withControls(previous, controls);
    if (!sessionIni.isEmpty() && !writePrivateFile(dir, "config.ini", sessionIni)) return false;
    QList<PlayerFile> files;
    if (!copyPlayerFiles(dir, profileId, files)) {
        error = tr("Cannot read the Steam Frame controller bindings or keyboard macros.");
        return false;
    }

    // Start with the resolved per-game rate. A manually configured network
    // rate, if enabled, takes precedence once the player has picked a link.
    const QString preset = settings.value("steamFrameXR/launcher/preset").toString();
    const int percent = preset == "fast" ? 75 : preset == "quality" ? 125 : 100;
    const int bitrate = int(qBound(qint64(500), qint64(prefs.bitrateKbps) * percent / 100, qint64(500000)));
    QString pacing = settings.value("steamFrameXR/launcher/pacing").toString();
    if (pacing != "latency" && pacing != "balanced" && pacing != "smoothness") {
        pacing = preset == "fast" ? "latency" : preset == "quality" ? "smoothness" : "balanced";
    }
    const QString mode = QStringLiteral("%1x%2x%3").arg(prefs.width).arg(prefs.height).arg(qMin(prefs.fps, 144));
    QStringList args{"--host", uuid, "--app", QString::number(app.id), "--mode", mode,
                     "--bitrate", QString::number(bitrate), "--pacing", pacing};
    if (settings.value("steamFrameXR/launcher/match_fps", false).toBool()) args << "--fps" << "match";
    if (settings.value("steamFrameXR/launcher/link_rates", false).toBool()) args << "--qt-link-rates";
    args << "--audio";
    switch (prefs.audioConfig) {
    case StreamingPreferences::AC_51_SURROUND: args << "51"; break;
    case StreamingPreferences::AC_71_SURROUND: args << "71"; break;
    default: args << "stereo"; break;
    }
    if (prefs.videoCodecConfig == StreamingPreferences::VCC_FORCE_H264) args << "--h264";
    if (prefs.videoCodecConfig == StreamingPreferences::VCC_FORCE_HEVC) args << "--qt-hevc";
    if (pyroWave) args << "--qt-pyrowave";
    if (prefs.videoDecoderSelection == StreamingPreferences::VDS_FORCE_SOFTWARE) args << "--sw-decode";
    if (prefs.packetSize > 0) args << "--packet-size" << QString::number(prefs.packetSize);
    if (!prefs.gameOptimizations) args << "--no-sops";
    if (prefs.playAudioOnHost) args << "--local-audio";
    args << "--qt-handoff-v1" << "--exit-to-caller";

    auto env = QProcessEnvironment::systemEnvironment();
    // The OpenXR player handles the Frame controllers itself.
    if (launcherEnabledSteamVirtualGamepad) env.remove(steamVirtualGamepadEnv);
    for (const char* name : {"LD_LIBRARY_PATH", "MESA_GL_VERSION_OVERRIDE", "MESA_GLSL_VERSION_OVERRIDE",
                             "QT_SCALE_FACTOR", "QSG_RENDER_LOOP", "QML_DISK_CACHE_PATH", "SDL_VIDEODRIVER",
                             "SDL_VIDEO_WAYLAND_WMCLASS", "SDL_VIDEO_X11_WMCLASS", "MLXR_APP_UUID"}) env.remove(name);
    // Never inherit capture consent from the desktop or a previous profile.
    env.insert("MLXR_ALLOW_ROI", settings.value("steamFrameXR/launcher/gaze_roi", false).toBool() ? "1" : "0");
    env.insert("MLXR_ALLOW_MIC", settings.value("steamFrameXR/launcher/mic_opus", false).toBool() ? "1" : "0");
    env.insert("MLXR_CONFIG_DIR", dir.absolutePath());
    env.insert("MLXR_QT_APP_NAME", app.name.simplified().remove(QChar::Null));
    // xrLookStart runs before the first host reply. Match the 1.4 layout
    // key (PC name + numeric app ID), including when a game is renamed.
    env.insert("MLXR_STREAM_PC", hostName);
    env.insert("MLXR_STREAM_APP", QString::number(app.id));
    process.setProgram(player.absoluteFilePath());
    process.setWorkingDirectory(bundle.absolutePath());
    process.setArguments(args);
    process.setProcessEnvironment(env);
    process.setProperty("pauseWifiScans", settings.value("steamFrameXR/launcher/pause_wifi_scans", false).toBool());
    const QFileInfo log(dashboardLog());
    if (log.isFile() && log.isReadable() && qgetenv("MOONLIGHT_KEEP_STEAM_DASHBOARD") != "1")
        process.setProperty("startupDashboardOffset", log.size());
#if defined(Q_OS_LINUX) && !defined(Q_OS_ANDROID) && QT_VERSION >= QT_VERSION_CHECK(6, 0, 0)
    const auto launcherPid = getpid();
    process.setChildProcessModifier([launcherPid] {
        prctl(PR_SET_PDEATHSIG, SIGTERM);
        if (getppid() != launcherPid) _exit(1);
    });
#endif
    QObject::connect(&process, qOverload<int, QProcess::ExitStatus>(&QProcess::finished), &process,
                     [state, profileId, previous, controls, files](int, QProcess::ExitStatus status) {
        for (const auto& file : files) savePlayerFile(QDir(state->path()), profileId, file);
        savePlayerSettings(QDir(state->path()), profileId, previous, controls, status);
        state->remove();
    });
    QObject::connect(&process, &QProcess::errorOccurred, &process, [state](QProcess::ProcessError failure) {
        if (failure == QProcess::FailedToStart) state->remove();
    });
    error.clear();
    return true;
}
