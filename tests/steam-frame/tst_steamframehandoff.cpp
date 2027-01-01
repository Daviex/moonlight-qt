#include "backend/identitymanager.h"
#include "backend/nvcomputer.h"
#include "backend/profilemanager.h"
#include "settings/streamingpreferences.h"
#include "settings/steamframesettings.h"
#include "streaming/steamframehandoff.h"

#include <QLocalServer>
#include <QLocalSocket>
#include <QMap>
#include <QProcess>
#include <QTemporaryDir>
#include <QtTest>

static QString profile;
QString ProfileManager::activeProfileId() { return profile; }
bool ProfileManager::hasActiveProfile() { return !profile.isEmpty(); }
void ProfileManager::beginProfileSettings(QSettings& settings, QString id) { settings.beginGroup("profiles/" + id); }
void ProfileManager::beginProfileSettings(QSettings& settings) { beginProfileSettings(settings, profile); }
namespace WMUtils {
bool isRunningWayland() { return false; }
bool isGpuSlow() { return false; }
}

class SteamFrameHandoffTest : public QObject
{
    Q_OBJECT
    QTemporaryDir store;
    QString playerPath;
    bool createdPlayer = false;
    NvComputer pc{};
    NvApp app;
    StreamingPreferences* prefs = nullptr;

    static QByteArray readFile(const QString& path) {
        QFile file(path);
        if (!file.open(QIODevice::ReadOnly)) return {};
        return file.readAll();
    }

private slots:
    void onlyDismissOurAutomaticStartupDashboard() {
        const QByteArray automatic = R"(| [DashboardRequest] Normalize {"dashboard_visibility_action":2,"target":{"frame_id":1,"page_id":1,"overlay_key":"valve.steam.desktopgame.2463427444"},"reason":"SetDockLocation"} {"dashboard_visibility_action":2})" "\n";
        const QByteArray appId("2463427444");
        using SteamFrameHandoff::startupMenuMatches;
        QVERIFY(startupMenuMatches(automatic + "| [Dashboard] ShowDashboardOverlay\n", appId));
        QVERIFY(!startupMenuMatches(automatic, "246342744"));
        QVERIFY(!startupMenuMatches(automatic, ""));
        QVERIFY(!startupMenuMatches(automatic.trimmed(), appId));
        QVERIFY(!startupMenuMatches(automatic + "| [DashboardRequest] Normalize {}\n", appId));
        QVERIFY(!startupMenuMatches(automatic + QByteArray(automatic).replace("SetDockLocation", "SystemButton"), appId));
        QVERIFY(!startupMenuMatches(QByteArray(automatic).replace("action\":2", "action\":3"), appId));
    }

    void initTestCase() {
        QVERIFY(store.isValid());
        qputenv("XDG_CONFIG_HOME", store.path().toUtf8());
        QCoreApplication::setOrganizationName("MoonlightTests");
        QCoreApplication::setApplicationName("SteamFrameHandoff");
        QSettings::setDefaultFormat(QSettings::IniFormat);
        QSettings::setPath(QSettings::IniFormat, QSettings::UserScope, store.path());
        QSettings::setPath(QSettings::IniFormat, QSettings::SystemScope, store.path());
        playerPath = QCoreApplication::applicationDirPath() + "/moonlight-xr";
        QFile player(playerPath);
        QVERIFY2(player.open(QIODevice::WriteOnly | QIODevice::NewOnly), "Run the suite from an isolated build directory");
        createdPlayer = true;
        QVERIFY(player.write("#!/bin/sh\nprintf '[room]\\nwidth=3\\n' > \"$MLXR_CONFIG_DIR/config.ini\"\nexit 11\n") > 0);
        QVERIFY(player.setPermissions(QFile::ReadOwner | QFile::WriteOwner | QFile::ExeOwner));
        player.close();
        profile = "one";
        prefs = StreamingPreferences::get();
        pc.uuid = "host-123";
        pc.name = "Living room\ncert = wrong.pem";
        pc.activeAddress = NvAddress("192.0.2.10", 48030);
        pc.localAddress = NvAddress("192.0.2.11", 48030);
        pc.remoteAddress = NvAddress("192.0.2.12", 49000);
        pc.activeHttpsPort = 48025;
        pc.serverCert = QSslCertificate(IdentityManager::get()->getCertificate());
        QVERIFY(!pc.serverCert.isNull());
        app.id = 42;
        app.name = "Game 42";
    }

    void init() {
        profile = "one";
        qputenv("MOONLIGHT_STEAM_FRAME_XR", "1");
        prefs->reload();
    }

    void profileEditor() {
        SteamFrameSettings editor;
        QSignalSpy changed(&editor, &SteamFrameSettings::settingsChanged);
        profile = "editor";
        QSettings store;
        ProfileManager::beginProfileSettings(store);
        const QByteArray layout("# private layout\n[screen.00000042]\nwidth_cm=612\n");
        store.setValue(editor.configKey, "[Screen]\nwidth_cm=101\nWIDTH_CM = 222\n" + layout);
        QCOMPARE(editor.getValue("screen/width_cm", 300).toInt(), 222);
        QVERIFY(editor.setValue("screen/width_cm", 305.0));
        QVERIFY(editor.setValue("display/glow", true));
        QVERIFY(editor.setValue("vr/environment", "auto"));
        QCOMPARE(changed.count(), 3);
        QVERIFY(store.value(editor.configKey).toByteArray().contains(layout));
        QVERIFY(!editor.setValue("screen/width_cm", "300\n[stream]"));
        QVERIFY(!editor.setValue("screen.00000042/width_cm", 400));
        profile = "another";
        QCOMPARE(editor.getValue("screen/width_cm", 300).toInt(), 300);
        QVERIFY(!editor.getValue("display/glow", false).toBool());
        profile = "editor";
        QCOMPARE(editor.getValue("screen/width_cm", 300).toInt(), 305);
        QVERIFY(editor.getValue("display/glow", false).toBool());
        QCOMPARE(editor.getValue("vr/environment", "").toString(), QString("auto"));
        QVERIFY(editor.resetValue("screen/width_cm"));
        QCOMPARE(editor.getValue("screen/width_cm", 300).toInt(), 300);
        QVERIFY(store.value(editor.configKey).toByteArray().contains(layout));
        profile.clear();
        QVERIFY(!editor.setValue("display/glow", false));
    }

    void legacyPassthrough() {
        profile = "legacy";
        SteamFrameSettings editor;
        QSettings settings;
        ProfileManager::beginProfileSettings(settings);
        settings.setValue(editor.configKey, QByteArray("[vr]\nenvironment = \"auto\"\npassthrough = true\npassthrough_glow_ok = true\n"));
        QCOMPARE(editor.getValue("vr/environment", "auto").toString(), QString("passthrough"));
        QVERIFY(editor.setValue("vr/environment", "auto"));
        QCOMPARE(editor.getValue("vr/environment", "auto").toString(), QString("auto"));
        QVERIFY(!editor.getValue("vr/passthrough", false).toBool());
        QVERIFY(editor.getValue("vr/passthrough_glow_ok", false).toBool());
    }

    void native16Profile() {
        profile = "native16";
        SteamFrameSettings editor;
        QSettings settings;
        ProfileManager::beginProfileSettings(settings);
        const QByteArray perGame("[screen.1234abcd]\nwidth_cm=345\n[screen.look.1234abcd]\nshape=4:3\n");
        settings.setValue(editor.configKey, "[vr]\ndepth_source=zipdepth-int8\n" + perGame);
        QCOMPARE(editor.getValue("vr/depth_source", "").toString(), QString("zipdepth-light"));
        QVERIFY(editor.setValue("vr/depth_source", "midas"));
        QCOMPARE(editor.getValue("vr/depth_source", "").toString(), QString("zipdepth"));
        QVERIFY(editor.setValue("vr/depth_source", "2"));
        QCOMPARE(editor.getValue("vr/depth_source", "").toString(), QString("off"));
        QVERIFY(editor.setValue("screen/per_app_look", true));
        QVERIFY(editor.setValue("vr/controllers_start", "gamepad"));
        QVERIFY(editor.setValue("vr/keyboard", "full_keyboard"));
        for (const auto& shape : {"auto", "4:3", "16:10", "16:9", "21:9", "32:9"}) {
            QVERIFY(editor.setValue("screen/shape", shape));
            QCOMPARE(editor.getValue("screen/shape", "").toString(), QString(shape));
        }
        QVERIFY(!editor.setValue("screen/shape", "9:9"));
        QVERIFY(!editor.setValue("screen/shape", "16:9\n[vr]"));
        QVERIFY(!editor.setValue("vr/keyboard", "16:9"));
        QVERIFY(!editor.setValue("screen.look.1234abcd/shape", "16:9"));
        QVERIFY(editor.resetValue("screen/shape"));
        QCOMPARE(editor.getValue("screen/shape", "auto").toString(), QString("auto"));
        QProcess child;
        QString error;
        QVERIFY2(SteamFrameHandoff::prepare(child, profile, pc, app, *prefs, error), qPrintable(error));
        const auto env = child.processEnvironment();
        QCOMPARE(env.value("MLXR_STREAM_PC"), QString("Living room cert = wrong.pem"));
        QCOMPARE(env.value("MLXR_STREAM_APP"), QString::number(app.id));
        const QDir state(env.value("MLXR_CONFIG_DIR"));
        const auto staged = readFile(state.filePath("config.ini"));
        QVERIFY(staged.contains(perGame));
        QVERIFY(staged.contains("controllers_start = gamepad"));
        QVERIFY(staged.contains("keyboard = full_keyboard"));
        QVERIFY(staged.contains("per_app_look = true"));
    }

    void batchResetAndExternalWriteback() {
        profile = "batch-reset";
        SteamFrameSettings editor;
        QSettings settings;
        ProfileManager::beginProfileSettings(settings);
        const QByteArray layout("[screen.123]\nwidth_cm=603\n# keep this comment\n");
        settings.setValue(editor.configKey, "\xef\xbb\xbf[Screen]\r\nWIDTH_CM=10\r\nwidth_cm=200\n" + layout);
        QCOMPARE(editor.getValue("screen/width_cm", 300).toInt(), 200);
        settings.setValue(editor.configKey, "[screen]\nwidth_cm=4\nwidth_cm=400\n[display]\nstats=\"ON\"\n" + layout);
        QCOMPARE(editor.getValue("screen/width_cm", 300).toInt(), 400);
        QVERIFY(editor.getValue("display/stats", false).toBool());
        QVERIFY(editor.setValue("launcher/pacing", "balanced"));
        QSignalSpy changes(&editor, &SteamFrameSettings::settingsChanged);
        QVERIFY(!editor.resetValues({"launcher/pacing", "screen.123/width_cm"}));
        QCOMPARE(editor.getValue("launcher/pacing", "preset").toString(), QString("balanced"));
        const QStringList keys = {"screen/width_cm", "display/stats", "launcher/pacing"};
        QVERIFY(editor.resetValues(keys));
        QCOMPARE(changes.count(), 1);
        QCOMPARE(settings.value(editor.configKey).toByteArray(), "[screen]\n[display]\n" + layout);
        QCOMPARE(editor.getValue("screen/width_cm", 300).toInt(), 300);
        QCOMPARE(editor.getValue("launcher/pacing", "preset").toString(), QString("preset"));
        QVERIFY(editor.resetValues(keys));
        QCOMPARE(changes.count(), 1);
    }

    void forcedExitKeepsLastPublishedSettings() {
        profile = "recover";
        QSettings settings;
        ProfileManager::beginProfileSettings(settings);
        const QByteArray published("# Moonlight XR Native settings.\n[vr]\n[screen]\n[display]\ngaze_overlay = true\n");
        const QByteArray saved("[screen]\nwidth_cm = 290\n");
        for (const auto& data : {published, published.left(45), QByteArray()}) {
            settings.setValue(SteamFrameSettings::configKey, saved);
            QProcess child;
            QString error;
            QVERIFY2(SteamFrameHandoff::prepare(child, profile, pc, app, *prefs, error), qPrintable(error));
            const QDir state(child.processEnvironment().value("MLXR_CONFIG_DIR"));
            QFile file(state.filePath("config.ini"));
            QVERIFY(file.open(QIODevice::WriteOnly | QIODevice::Truncate));
            QCOMPARE(file.write(data), qint64(data.size()));
            file.close();
            child.setWorkingDirectory(state.absolutePath());
            child.start("/bin/sh", {"-c", "echo partial > config.ini.tmp; kill -KILL $$"},
                        QIODevice::ReadOnly);
            QVERIFY(child.waitForFinished());
            QCOMPARE(child.exitStatus(), QProcess::CrashExit);
            QVERIFY(!state.exists());
            QCOMPARE(settings.value(SteamFrameSettings::configKey).toByteArray(), data == published ? published : saved);
        }
    }

    void readPictureSection() {
        profile = "many-layouts";
        SteamFrameSettings editor;
        QSettings settings;
        ProfileManager::beginProfileSettings(settings);
        QByteArray ini("[display]\nstats=true\nstats_style=hud\n[vr]\npicture_gamma=110\n");
        for (int i = 0; i < 250; ++i) {
            ini += "[screen." + QByteArray::number(i) + "]\nwidth_cm=300\ndistance_cm=250\nheight_cm=0\n";
        }
        settings.setValue(editor.configKey, ini);
        const QStringList keys = {"display/stats", "display/stats_style", "display/gaze_overlay",
            "display/foveated", "vr/picture_brightness", "vr/picture_contrast", "vr/picture_gamma",
            "vr/picture_saturation", "display/sharpen", "display/supersample"};
        QBENCHMARK {
            for (const auto& key : keys) editor.getValue(key, QString());
        }
    }

    void configuredPlayerAndPrivateFiles() {
        QProcess child;
        QString error;
        prefs->width = 2560;
        prefs->height = 1600;
        prefs->fps = 90;
        prefs->bitrateKbps = 45000;
        prefs->audioConfig = StreamingPreferences::AC_51_SURROUND;
        prefs->videoCodecConfig = StreamingPreferences::VCC_FORCE_H264;
        QVERIFY2(SteamFrameHandoff::prepare(child, profile, pc, app, *prefs, error), qPrintable(error));
        QCOMPARE(child.program(), playerPath);
        QCOMPARE(child.workingDirectory(), QCoreApplication::applicationDirPath());
        QVERIFY(child.arguments().contains("--qt-handoff-v1"));
        QVERIFY(child.arguments().contains("--h264"));
        QVERIFY(child.arguments().contains("2560x1600x90"));
        QVERIFY(child.arguments().contains("45000"));
        QVERIFY(child.arguments().contains("51"));
        const QDir state(child.processEnvironment().value("MLXR_CONFIG_DIR"));
        QCOMPARE(readFile(state.filePath("uniqueid")).trimmed(), IdentityManager::get()->getUniqueId().toLatin1());
        QCOMPARE(readFile(state.filePath("client.pem")), IdentityManager::get()->getCertificate());
        QCOMPARE(readFile(state.filePath("client.key")), IdentityManager::get()->getPrivateKey());
        QCOMPARE(readFile(state.filePath("server.pem")), pc.serverCert.toPem());
        QVERIFY(!(QFileInfo(state.path()).permissions() & (QFile::ReadGroup | QFile::ReadOther)));
        QVERIFY(!(QFileInfo(state.filePath("client.key")).permissions() & (QFile::ReadGroup | QFile::ReadOther)));
        const auto hosts = readFile(state.filePath("hosts.ini"));
        QVERIFY(hosts.contains("address = 192.0.2.10\n"));
        QVERIFY(hosts.contains("extra_addresses = 192.0.2.11\n"));
        QVERIFY(!hosts.contains("192.0.2.12"));
        QVERIFY(hosts.contains("http_port = 48030\nhttps_port = 48025\ncert = server.pem\n"));
        QVERIFY(!hosts.contains("\ncert = wrong.pem"));
        child.start();
        QVERIFY(child.waitForFinished());
        QCOMPARE(child.exitCode(), 11);
        QVERIFY(!state.exists());
        QCOMPARE(QSettings().value("profiles/one/steamFrameXR/configIni").toByteArray(), QByteArray("[room]\nwidth=3\n"));

        // A different profile gets its own keypair and has no saved room yet.
        profile = "two";
        IdentityManager::reset();
        QProcess second;
        QVERIFY2(SteamFrameHandoff::prepare(second, profile, pc, app, *prefs, error), qPrintable(error));
        const QDir otherState(second.processEnvironment().value("MLXR_CONFIG_DIR"));
        QVERIFY(!otherState.exists("config.ini"));
        QVERIFY(readFile(otherState.filePath("client.pem")) != pc.serverCert.toPem());
        profile = "one";
        IdentityManager::reset();
        second.start();
        QVERIFY(second.waitForFinished());
        QVERIFY(!QSettings().contains("profiles/two/steamFrameXR/configIni"));
        QProcess restored;
        QVERIFY2(SteamFrameHandoff::prepare(restored, profile, pc, app, *prefs, error), qPrintable(error));
        QCOMPARE(readFile(QDir(restored.processEnvironment().value("MLXR_CONFIG_DIR")).filePath("config.ini")),
                 QByteArray("[room]\nwidth=3\n"));
    }

    void gameControllerOverridesStayLocal() {
        profile = "xr-game";
        QSettings settings;
        ProfileManager::beginProfileSettings(settings);
        const QByteArray initial("[vr]\nrumble_intensity = 90\npad_gyro = off\n");
        settings.setValue(SteamFrameSettings::configKey, initial);
        auto game = prefs->createTransientCopy();
        game->applyGameOverrides({{"xrrumble", 0}, {"xrrumblemix", 1}, {"xrgrip", 2},
                                  {"xrgyro", 1}, {"xrgyrotrigger", 1}});
        QProcess child;
        QString error;
        QVERIFY2(SteamFrameHandoff::prepare(child, profile, pc, app, *game, error), qPrintable(error));
        const QDir state(child.processEnvironment().value("MLXR_CONFIG_DIR"));
        const auto ini = readFile(state.filePath("config.ini"));
        QVERIFY(ini.contains("rumble_intensity = 0\n"));
        QVERIFY(ini.contains("rumble_mix = split\n"));
        QVERIFY(ini.contains("pad_grip = stick_clicks\n"));
        QVERIFY(ini.contains("pad_gyro = controller\n"));
        QVERIFY(ini.contains("pad_gyro_ratchet = stick_touch\n"));
        QCOMPARE(settings.value(SteamFrameSettings::configKey).toByteArray(), initial);
        child.start();
        QVERIFY(child.waitForFinished());
        const auto saved = settings.value(SteamFrameSettings::configKey).toByteArray();
        QVERIFY(saved.contains("[room]\nwidth=3\n"));
        QVERIFY(saved.contains("pad_gyro = off\n"));
        QVERIFY(saved.contains("rumble_intensity = 90\n"));
        QVERIFY(!saved.contains("pad_grip"));
        QVERIFY(!saved.contains("rumble_mix"));
        QVERIFY(!saved.contains("pad_gyro_ratchet"));
    }

    void controllerOverridesFollowProfile() {
        QDir root(store.filePath("moonlight-xr"));
        QVERIFY(root.mkpath("profiles/one"));
        for (const QString& name : QStringList{"bindings.ini", "macros.ini", "profiles/one/bindings.ini"}) {
            QFile file(root.filePath(name));
            QVERIFY(file.open(QIODevice::WriteOnly));
            QCOMPARE(file.write(name.toUtf8()), name.size());
        }
        for (const QString& id : QStringList{"one", "two"}) {
            profile = id;
            QProcess child;
            QString error;
            QVERIFY2(SteamFrameHandoff::prepare(child, id, pc, app, *prefs, error), qPrintable(error));
            const auto env = child.processEnvironment();
            QCOMPARE(env.value("MLXR_QT_APP_NAME"), app.name);
            const QDir dir(env.value("MLXR_CONFIG_DIR"));
            QCOMPARE(readFile(dir.filePath("bindings.ini")), QByteArray(id == "one" ? "profiles/one/bindings.ini" : "bindings.ini"));
            QCOMPARE(readFile(dir.filePath("macros.ini")), QByteArray("macros.ini"));
        }
        profile = "one";
    }

    void nativeMacroEditor() {
        profile = "macro-editor";
        const QDir root(store.filePath("moonlight-xr"));
        QVERIFY(root.mkpath("."));
        const QString shared = root.filePath("macros.ini");
        const QString local = root.filePath("profiles/macro-editor/macros.ini");
        auto write = [](const QString& path, const QByteArray& data) {
            QFile file(path);
            return file.open(QIODevice::WriteOnly) && file.write(data) == data.size();
        };
        const QByteArray inherited("[macros]\nHelp=F1\n");
        const QByteArray edited("[macros]\nHelp=F1\nSave=Ctrl+S\n");
        QVERIFY(write(shared, inherited));
        auto runPlayer = [&](const QByteArray& expected, const QByteArray& change = {},
                             const QByteArray& concurrent = {}) {
            QProcess child;
            QString error;
            QVERIFY2(SteamFrameHandoff::prepare(child, profile, pc, app, *prefs, error), qPrintable(error));
            const QDir state(child.processEnvironment().value("MLXR_CONFIG_DIR"));
            const auto temp = state.filePath("macros.ini");
            QCOMPARE(readFile(temp), expected);
            if (!change.isNull()) QVERIFY(write(temp, change));
            if (!concurrent.isNull()) QVERIFY(write(local, concurrent));
            child.start();
            QVERIFY(child.waitForFinished());
            QVERIFY(!state.exists());
            QCOMPARE(readFile(shared), inherited);
        };
        runPlayer(inherited);
        QVERIFY(!QFileInfo::exists(local));
        runPlayer(inherited, edited);
        QCOMPARE(readFile(local), edited);
        runPlayer(edited, QByteArray("bad\0data", 8));
        QCOMPARE(readFile(local), edited);
        runPlayer(edited, edited + "Quit=Alt+F4\n", "external");
        QCOMPARE(readFile(local), QByteArray("external"));
        runPlayer("external", ""); // deleted the last macro, keep an empty override
        QVERIFY(QFileInfo::exists(local));
        QCOMPARE(readFile(local).size(), 0);
        QVERIFY(!(QFileInfo(local).permissions() & (QFile::ReadGroup | QFile::ReadOther)));
    }

    void nativeHistoryFiles() {
        const QDir root(store.filePath("moonlight-xr"));
        QVERIFY(root.mkpath("."));
        const QMap<QString, QByteArray> histories = {
            {"session-history.txt",
             "# Moonlight XR: the last streams of each PC and app, for the Graphs stats' History. PC and app (a hash), start,\n"
             "# seconds, width, height, fps asked for, codec, 10-bit, HDR, fps x10, 1% low x10, missed, loss % x100, peak C\n"
             "abc0123456789def 1700000000 90 2560 1440 60 2 0 0 599 531 0 10 54\n"},
            {"netpath-history.ini",
             "# Moonlight XR: how the last stream went on each network path. Numbers only.\n"
             "[home]\nframes=3201\nlost=13\njitter_ms=1.25\nrtt_ms=3.20\ntime=1700000000\n"},
            {"host-apps.ini",
             "# Moonlight XR for Frame: what each PC did with its app after this client left it: keeps, or ends\n"
             "# and how many times in a row (the network failover stays on its link from 2)\nhost-123 42 keeps\n"}
        };
        auto write = [](const QString& path, const QByteArray& data) {
            QFile file(path);
            return file.open(QIODevice::WriteOnly) && file.write(data) == data.size();
        };
        for (auto it = histories.cbegin(); it != histories.cend(); ++it)
            QVERIFY(write(root.filePath(it.key()), it.value()));

        profile = "history";
        const QDir saved(root.filePath("profiles/history"));
        QProcess child;
        QString error;
        QVERIFY2(SteamFrameHandoff::prepare(child, profile, pc, app, *prefs, error), qPrintable(error));
        const QDir state(child.processEnvironment().value("MLXR_CONFIG_DIR"));
        for (auto it = histories.cbegin(); it != histories.cend(); ++it) {
            QVERIFY(!state.exists(it.key())); // no global history fallback
            QVERIFY(write(state.filePath(it.key()), it.value()));
        }
        QVERIFY(write(state.filePath("session-history.txt.tmp"), "partial"));
        child.start();
        QVERIFY(child.waitForFinished());
        QCOMPARE(saved.entryList(QDir::Files, QDir::Name), QStringList(histories.keys()));
        for (const auto& id : QStringList{"history", "other-history"}) {
            profile = id;
            QProcess next;
            QVERIFY2(SteamFrameHandoff::prepare(next, profile, pc, app, *prefs, error), qPrintable(error));
            const QDir session(next.processEnvironment().value("MLXR_CONFIG_DIR"));
            for (auto it = histories.cbegin(); it != histories.cend(); ++it) {
                QCOMPARE(session.exists(it.key()), id == "history");
                if (id == "history") QCOMPARE(readFile(session.filePath(it.key())), it.value());
                QVERIFY(write(session.filePath(it.key()), "partial\n"));
            }
            next.start();
            QVERIFY(next.waitForFinished());
        }
        for (auto it = histories.cbegin(); it != histories.cend(); ++it) {
            QCOMPARE(readFile(saved.filePath(it.key())), it.value());
            QVERIFY(!(QFileInfo(saved.filePath(it.key())).permissions() & (QFile::ReadGroup | QFile::ReadOther)));
            QVERIFY(!root.exists("profiles/other-history/" + it.key()));
        }
    }

    void rejectsUnsupportedOrStaleLaunches() {
        QString error;
        QProcess child;
        qunsetenv("MOONLIGHT_STEAM_FRAME_XR");
        QVERIFY(!SteamFrameHandoff::isEnabled());
        QVERIFY(!SteamFrameHandoff::prepare(child, profile, pc, app, *prefs, error));
        qputenv("MOONLIGHT_STEAM_FRAME_XR", "1");
        QVERIFY(!SteamFrameHandoff::prepare(child, "different-profile", pc, app, *prefs, error));
        prefs->videoCodecConfig = StreamingPreferences::VCC_FORCE_AV1;
        QVERIFY(!SteamFrameHandoff::prepare(child, profile, pc, app, *prefs, error));
        QVERIFY(!error.isEmpty());
        prefs->videoCodecConfig = StreamingPreferences::VCC_AUTO;
        prefs->enableHdr = true;
        QVERIFY(!SteamFrameHandoff::prepare(child, profile, pc, app, *prefs, error));
        QVERIFY(child.program().isEmpty());
    }

    void pyroWaveIsExplicitAndSdrOnly() {
        QString error;
        prefs->videoCodecConfig = StreamingPreferences::VCC_FORCE_PYROWAVE;
        prefs->width = 1920;
        prefs->height = 1080;
        prefs->bitrateKbps = 750000;
        QProcess child;
        QVERIFY2(SteamFrameHandoff::prepare(child, profile, pc, app, *prefs, error), qPrintable(error));
        QVERIFY(child.arguments().contains("--qt-pyrowave"));
        QVERIFY(!child.arguments().contains("--h264"));
        QVERIFY(child.arguments().contains("500000"));
        QProcess rejected;
        prefs->enableYUV444 = true;
        QVERIFY(!SteamFrameHandoff::prepare(rejected, profile, pc, app, *prefs, error));
        prefs->enableYUV444 = false;
        prefs->height++;
        QVERIFY(!SteamFrameHandoff::prepare(rejected, profile, pc, app, *prefs, error));
        prefs->height--;
        prefs->videoDecoderSelection = StreamingPreferences::VDS_FORCE_SOFTWARE;
        QVERIFY(!SteamFrameHandoff::prepare(rejected, profile, pc, app, *prefs, error));
    }

    void nativeModeBoundsAndForcedHevc() {
        QProcess child;
        QString error;
        prefs->width = 16385;
        prefs->height = 1600;
        prefs->fps = 200;
        prefs->bitrateKbps = 32000;
        prefs->videoCodecConfig = StreamingPreferences::VCC_FORCE_HEVC;
        QVERIFY(!SteamFrameHandoff::prepare(child, profile, pc, app, *prefs, error));
        prefs->width = 2560;
        prefs->height = 63;
        QVERIFY(!SteamFrameHandoff::prepare(child, profile, pc, app, *prefs, error));
        prefs->height = 1600;
        prefs->bitrateKbps = 499;
        QVERIFY(!SteamFrameHandoff::prepare(child, profile, pc, app, *prefs, error));
        prefs->bitrateKbps = 500;
        const QByteArray saved("[stream]\ncodec = h264\nbitrate_wifi = 75000\n[screen]\nwidth_cm = 420\n");
        QSettings().setValue("profiles/one/steamFrameXR/configIni", saved);
        QVERIFY2(SteamFrameHandoff::prepare(child, profile, pc, app, *prefs, error), qPrintable(error));
        QVERIFY(child.arguments().contains("--qt-hevc"));
        QVERIFY(!child.arguments().contains("--h264"));
        QVERIFY(child.arguments().contains("2560x1600x144"));
        QVERIFY(child.arguments().contains("500"));
        const QDir state(child.processEnvironment().value("MLXR_CONFIG_DIR"));
        QCOMPARE(readFile(state.filePath("config.ini")), saved);
    }

    void launcherGamepadEnvironment() {
        const char* setting = "SDL_GAMECONTROLLER_ALLOW_STEAM_VIRTUAL_GAMEPAD";
        qunsetenv(setting);
        qunsetenv("MOONLIGHT_STEAM_FRAME_XR");
        SteamFrameHandoff::configureLauncherGamepad();
        QVERIFY(!qEnvironmentVariableIsSet(setting));
        qputenv("MOONLIGHT_STEAM_FRAME_XR", "1");

        QString error;
        for (const QByteArray& value : {QByteArray("0"), QByteArray("1"), QByteArray("")}) {
            QVERIFY(qputenv(setting, value));
            SteamFrameHandoff::configureLauncherGamepad();
            QCOMPARE(qgetenv(setting), value);
            QProcess child;
            QVERIFY2(SteamFrameHandoff::prepare(child, profile, pc, app, *prefs, error), qPrintable(error));
            QVERIFY(child.processEnvironment().contains(setting));
            QCOMPARE(child.processEnvironment().value(setting).toLatin1(), value);
        }

        qunsetenv(setting);
        SteamFrameHandoff::configureLauncherGamepad();
        QCOMPARE(qgetenv(setting), QByteArray("1"));
        QProcess child;
        QVERIFY2(SteamFrameHandoff::prepare(child, profile, pc, app, *prefs, error), qPrintable(error));
        QVERIFY(!child.processEnvironment().contains(setting));
    }

    void physicalGamepadCard() {
        profile = "physical-pad";
        SteamFrameSettings editor;
        QCOMPARE(editor.getValue("vr/pad_card", "auto").toString(), QString("auto"));
        QVERIFY(editor.setValue("vr/pad_card", "off"));
        const auto ini = QSettings().value("profiles/physical-pad/steamFrameXR/configIni").toByteArray();
        QVERIFY(ini.contains("[vr]\npad_card = off"));
        profile = "another-pad";
        QCOMPARE(editor.getValue("vr/pad_card", "auto").toString(), QString("auto"));
        profile = "physical-pad";
        QCOMPARE(editor.getValue("vr/pad_card", "auto").toString(), QString("off"));
        QVERIFY(editor.resetValue("vr/pad_card"));
        QCOMPARE(editor.getValue("vr/pad_card", "auto").toString(), QString("auto"));
    }

    void wifiScanLease_data() {
        QTest::addColumn<bool>("enabled");
        QTest::addColumn<QByteArray>("reply");
        QTest::newRow("default-off") << false << QByteArray();
        QTest::newRow("paused") << true << QByteArray("paused\n");
        QTest::newRow("unchanged") << true << QByteArray("unchanged\n");
        QTest::newRow("unavailable") << true << QByteArray("unavailable\n");
        QTest::newRow("oversized") << true << QByteArray(64, 'x');
    }

    void wifiScanLease() {
        QFETCH(bool, enabled);
        QFETCH(QByteArray, reply);
        profile = QString("wifi-") + QTest::currentDataTag();
        QLocalServer service;
        QVERIFY(service.listen(store.filePath("wifi.sock")));
        SteamFrameSettings editor;
        if (enabled) QVERIFY(editor.setValue("launcher/pause_wifi_scans", true));
        QProcess child;
        QString error;
        QVERIFY2(SteamFrameHandoff::prepare(child, profile, pc, app, *prefs, error), qPrintable(error));
        // A later edit must affect only the next stream.
        QVERIFY(editor.setValue("launcher/pause_wifi_scans", !enabled));
        SteamFrameHandoff::pauseWifiScans(child, service.fullServerName());
        QVERIFY(!child.findChild<QLocalSocket*>());
        child.start("/bin/cat", QStringList{});
        QVERIFY(child.waitForStarted());
        SteamFrameHandoff::pauseWifiScans(child, service.fullServerName());
        if (!enabled) {
            QVERIFY(!child.findChild<QLocalSocket*>());
            QVERIFY(!service.hasPendingConnections());
        }
        else {
            QTRY_VERIFY(service.hasPendingConnections());
            auto* peer = service.nextPendingConnection();
            QTRY_VERIFY(peer->canReadLine());
            QCOMPARE(peer->readAll(), QByteArray("pause\n"));
            QCOMPARE(peer->write(reply.left(2)), 2);
            peer->flush();
            auto* socket = child.findChild<QLocalSocket*>();
            QVERIFY(socket);
            QTRY_COMPARE(socket->bytesAvailable(), 2);
            QCOMPARE(peer->write(reply.mid(2)), reply.size() - 2);
            if (reply == "paused\n") {
                QTRY_COMPARE(socket->bytesAvailable(), 0);
                QCOMPARE(peer->state(), QLocalSocket::ConnectedState);
                child.closeWriteChannel();
                QVERIFY(child.waitForFinished());
            }
            QTRY_COMPARE(peer->state(), QLocalSocket::UnconnectedState);
        }
        if (child.state() == QProcess::Running) {
            child.closeWriteChannel();
            QVERIFY(child.waitForFinished());
        }
    }

    void xrVideoProfile() {
        profile = "video";
        SteamFrameSettings editor;
        prefs->width = 2560;
        prefs->height = 1440;
        prefs->fps = 60;
        prefs->bitrateKbps = 40000;
        prefs->videoCodecConfig = StreamingPreferences::VCC_FORCE_HEVC;
        QString error;
        QProcess fixed;
        QVERIFY2(SteamFrameHandoff::prepare(fixed, profile, pc, app, *prefs, error), qPrintable(error));
        QVERIFY(fixed.arguments().contains("2560x1440x60"));
        QVERIFY(fixed.arguments().contains("40000"));
        QVERIFY(fixed.arguments().contains("balanced"));
        QVERIFY(!fixed.arguments().contains("--fps"));
        QVERIFY(!fixed.arguments().contains("--qt-link-rates"));
        QCOMPARE(fixed.processEnvironment().value("MLXR_ALLOW_MIC"), QString("0"));
        QCOMPARE(fixed.processEnvironment().value("MLXR_ALLOW_ROI"), QString("0"));
        QVERIFY(editor.setValue("launcher/gaze_roi", true));

        QVERIFY(editor.setValue("launcher/preset", "fast"));
        QVERIFY(editor.setValue("launcher/match_fps", true));
        QVERIFY(editor.setValue("launcher/link_rates", true));
        QVERIFY(editor.setValue("stream/bitrate_wifi", 35000));
        QProcess fast;
        QVERIFY2(SteamFrameHandoff::prepare(fast, profile, pc, app, *prefs, error), qPrintable(error));
        QCOMPARE(fast.processEnvironment().value("MLXR_ALLOW_MIC"), QString("0"));
        QCOMPARE(fast.processEnvironment().value("MLXR_ALLOW_ROI"), QString("1"));
        QVERIFY(editor.setValue("launcher/mic_opus", true));
        QVERIFY(editor.resetValue("launcher/gaze_roi"));
        const auto args = fast.arguments();
        QVERIFY(args.contains("--fps") && args.contains("match"));
        QVERIFY(args.contains("--qt-link-rates"));
        QVERIFY(args.contains("30000") && args.contains("latency"));
        QVERIFY(args.contains("--qt-hevc"));
        const auto ini = readFile(QDir(fast.processEnvironment().value("MLXR_CONFIG_DIR")).filePath("config.ini"));
        QVERIFY(ini.contains("bitrate_wifi = 35000"));
        QVERIFY(!ini.contains("[launcher]"));

        QVERIFY(editor.setValue("launcher/preset", "quality"));
        QVERIFY(editor.resetValue("launcher/match_fps"));
        QProcess quality;
        QVERIFY2(SteamFrameHandoff::prepare(quality, profile, pc, app, *prefs, error), qPrintable(error));
        QCOMPARE(quality.processEnvironment().value("MLXR_ALLOW_MIC"), QString("1"));
        QCOMPARE(quality.processEnvironment().value("MLXR_ALLOW_ROI"), QString("0"));
        QVERIFY(quality.arguments().contains("50000") && quality.arguments().contains("smoothness"));
        QVERIFY(!quality.arguments().contains("--fps"));
        QVERIFY(editor.setValue("launcher/pacing", "latency"));
        prefs->bitrateKbps = 450000;
        QProcess capped;
        QVERIFY2(SteamFrameHandoff::prepare(capped, profile, pc, app, *prefs, error), qPrintable(error));
        QVERIFY(capped.arguments().contains("500000") && capped.arguments().contains("latency"));
        QCOMPARE(editor.getValue("launcher/preset", "balanced").toString(), QString("quality"));
        profile = "another";
        QCOMPARE(editor.getValue("launcher/preset", "balanced").toString(), QString("balanced"));
        QVERIFY(!editor.getValue("launcher/link_rates", false).toBool());
    }

    void lastStreamDiagnostics() {
        SteamFrameSettings editor;
        profile = "diagnostics";
        QVariantMap summary;
        for (auto field : {"fdm 2", "eye_width 3408", "eye_height 3408", "gaze 1", "path 1",
                           "width 2560", "height 1440", "fps 90", "bitrate 40000", "path 2",
                           "fec_events 0", "rfi_drops 8028", "rtt_mean 4", "display_ms 36"}) {
            editor.readDiagnostic(summary, QByteArray("MLXR_DIAG ") + field);
        }
        const auto valid = summary;
        QCOMPARE(valid.size(), 13);
        QCOMPARE(valid.value("path").toInt(), 2);
        for (auto field : {"uplink 4", "gaze_x 17", "gaze 123", "fdm off", "fps -1", "path 5", "host 123",
                           "width 123456789", "height 0", "bitrate 900000", "fps 60 extra",
                           "fec_events -1", "rfi_drops 2147483648", "rtt_mean 60001", "display_ms 0"}) {
            editor.readDiagnostic(summary, QByteArray("MLXR_DIAG ") + field);
        }
        QCOMPARE(summary, valid);
        editor.saveDiagnostics(profile, summary);
        QCOMPARE(editor.getValue("diagnostics/last_stream", QVariant()).toMap(), valid);
        profile = "other-diagnostics";
        editor.saveDiagnostics("diagnostics", {});
        QVERIFY(!editor.getValue("diagnostics/last_stream", QVariant()).isValid());
        profile = "diagnostics";
        QCOMPARE(editor.getValue("diagnostics/last_stream", QVariant()).toMap(), valid);
    }

    void cleanupTestCase() {
        IdentityManager::reset();
        if (createdPlayer) QVERIFY(QFile::remove(playerPath));
    }
};

QTEST_GUILESS_MAIN(SteamFrameHandoffTest)
#include "tst_steamframehandoff.moc"
