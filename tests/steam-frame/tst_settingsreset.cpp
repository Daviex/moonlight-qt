#include "backend/profilemanager.h"
#include "settings/steamframesettings.h"

#include <QQmlApplicationEngine>
#include <QQuickItem>
#include <QQuickWindow>
#include <QSettings>
#include <QTemporaryDir>
#include <QtTest>

// Keep the real editor, its singleton and the two storage formats. Only
// profile selection and SDL navigation are supplied by the test.
static QString profile;
QString ProfileManager::activeProfileId() { return profile; }
bool ProfileManager::hasActiveProfile() { return !profile.isEmpty(); }
void ProfileManager::beginProfileSettings(QSettings& settings, QString id) { settings.beginGroup("profiles/" + id); }
void ProfileManager::beginProfileSettings(QSettings& settings) { beginProfileSettings(settings, profile); }

class SettingsResetTest : public QObject
{
    Q_OBJECT

    static QVariant differentValue(const QVariantMap& row) {
        const auto initial = row.value("fallback");
        if (row.contains("values")) {
            const auto choices = row.value("values").toList();
            for (const auto& choice : choices)
                if (choice != initial) return choice;
            return {};
        }
        if (initial.userType() == QMetaType::Bool) return !initial.toBool();
        const int step = row.value("step").toInt();
        return initial.toInt() + (initial.toInt() + step <= row.value("maximum").toInt() ? step : -step);
    }

    // Repeater and Loader delegates are in the visual tree.
    static QQuickItem* control(QQuickItem* parent, const QString& key) {
        if (parent->objectName() == key) return parent;
        for (auto item : parent->childItems())
            if (auto match = control(item, key)) return match;
        return nullptr;
    }

    static void checkControls(QQuickItem* content, const QVariantList& rows, const QVariantMap& expected) {
        for (const auto& spec : rows) {
            const auto row = spec.toMap();
            const auto key = row.value("key").toString();
            auto field = control(content, key);
            QVERIFY2(field, qPrintable(key));
            QVariant shown;
            if (row.contains("values"))
                shown = row.value("values").toList().value(field->property("currentIndex").toInt());
            else
                shown = field->property(row.value("fallback").userType() == QMetaType::Bool ? "checked" : "value");
            QVERIFY2(shown == expected.value(key), qPrintable(key + " displays " + shown.toString()));
        }
    }

private slots:
    void resetSections() {
        QTemporaryDir store;
        QVERIFY(store.isValid());
        QCoreApplication::setOrganizationName("MoonlightTests");
        QCoreApplication::setApplicationName("SteamFrameSettingsReset");
        QSettings::setDefaultFormat(QSettings::IniFormat);
        QSettings::setPath(QSettings::IniFormat, QSettings::UserScope, store.path());
        QSettings::setPath(QSettings::IniFormat, QSettings::SystemScope, store.path());
        QVERIFY(QSettings().fileName().startsWith(store.path() + "/"));

        profile = "first";
        SteamFrameSettings editor;
        qmlRegisterSingletonInstance("SteamFrameSettings", 1, 0, "SteamFrameSettings", &editor);
        QQmlApplicationEngine engine;
        engine.addImportPath(MOCKS_PATH);
        engine.loadData(R"(
            import QtQuick 2.12
            import QtQuick.Controls 2.5
            ApplicationWindow {
                width: 1280; height: 800; visible: true
                SteamFrameSettingsPane { id: dialog; anchors.fill: parent }
                function showEditor() { dialog.visible = true; dialog.activate() }
            }
        )", QUrl::fromLocalFile(GUI_PATH "/SettingsReset.qml"));
        QCOMPARE(engine.rootObjects().size(), 1);
        auto window = qobject_cast<QQuickWindow*>(engine.rootObjects().first());
        QVERIFY(window);
        auto dialog = window->findChild<QObject*>("steamFrameSettingsPane");
        QVERIFY(dialog);
        auto content = dialog->property("contentItem").value<QQuickItem*>();
        QVERIFY(content);
        auto picker = control(content, "xrSectionPicker");
        auto reset = control(content, "xrResetSection");
        auto done = control(content, "frameSettingsDone");
        QVERIFY(picker && reset && done);
        QVERIFY(QMetaObject::invokeMethod(window, "showEditor"));
        QTRY_VERIFY(dialog->property("visible").toBool());

        // Use the live model so every new row participates, including rows
        // disabled on this machine or conditional on another setting.
        const auto sections = dialog->property("sections").value<QJSValue>().toVariant().toList();
        QVariantMap defaults, changed;
        QStringList hiddenScreen = {"screen/size_cm", "screen/size_shape"};
        for (const auto& section : sections) {
            const auto rows = section.toMap().value("rows").toList();
            QVERIFY(!rows.isEmpty() || section.toMap().contains("launcher"));
            for (const auto& spec : rows) {
                const auto row = spec.toMap();
                const auto key = row.value("key").toString();
                const auto value = differentValue(row);
                QVERIFY2(!key.isEmpty() && !defaults.contains(key), qPrintable(key));
                defaults[key] = row.value("fallback");
                QVERIFY2(value.isValid() && value != defaults[key], qPrintable(key));
                changed[key] = value;
                QVERIFY(QMetaObject::invokeMethod(dialog, "write", Q_ARG(QVariant, spec), Q_ARG(QVariant, value)));
                QVERIFY2(dialog->property("errorMessage").toString().isEmpty(), qPrintable(key));
                if (key == "screen/width_cm")
                    hiddenScreen += section.toMap().value("resetAlso").toStringList();
            }
        }
        QVERIFY(changed.size() >= 70);
        // Make sure neither the first reset nor a later one touches another profile.
        profile = "second";
        for (auto it = changed.cbegin(); it != changed.cend(); ++it) {
            QCOMPARE(editor.getValue(it.key(), defaults[it.key()]), defaults[it.key()]);
            QVERIFY(editor.setValue(it.key(), it.value()));
        }
        profile = "first";
        // The player also reads these non-UI values. In particular older
        // configs can force passthrough even when Environment shows Auto.
        QVERIFY(editor.setValue("vr/passthrough", true));
        QVERIFY(hiddenScreen.contains("screen/azimuth_deg"));
        QVERIFY(hiddenScreen.contains("screen/back_distance_cm"));
        for (const auto& key : hiddenScreen)
            QVERIFY2(editor.setValue(key, 24), qPrintable(key));
        auto expected = changed;
        for (int i = 0; i < sections.size(); ++i) {
            const auto rows = sections[i].toMap().value("rows").toList();
            QVERIFY(picker->setProperty("currentIndex", i));
            if (rows.isEmpty()) {
                QVERIFY(!reset->isVisible());
                continue;
            }
            checkControls(content, rows, changed);
            QVERIFY(reset->isEnabled() && reset->isVisible());
            // The first XR category adds the reset action to the responsive footer.
            // Wait for its layout before using the button's screen coordinates.
            QTRY_VERIFY(reset->width() > 0 && reset->mapToScene(reset->boundingRect().topRight()).x() <=
                        done->mapToScene(QPointF()).x());
            QTest::mouseClick(window, Qt::LeftButton, Qt::NoModifier,
                              reset->mapToScene(reset->boundingRect().center()).toPoint());
            QVERIFY(dialog->property("errorMessage").toString().isEmpty());
            SteamFrameSettings fresh;
            for (const auto& spec : rows) {
                const auto key = spec.toMap().value("key").toString();
                expected[key] = defaults[key];
                // A reset must remove the override, not write today's default.
                QVERIFY2(fresh.getValue(key, changed[key]) == changed[key], qPrintable(key));
            }
            checkControls(content, rows, defaults);
            const bool screenReset = expected["screen/width_cm"] == defaults["screen/width_cm"];
            const bool roomReset = expected["vr/environment"] == defaults["vr/environment"];
            for (const auto& key : hiddenScreen)
                QVERIFY2(fresh.getValue(key, -1).toInt() == (screenReset ? -1 : 24), qPrintable(key));
            QCOMPARE(fresh.getValue("vr/passthrough", false).toBool(), !roomReset);
            QCOMPARE(fresh.getValue("vr/passthrough", true).toBool(), true);

            // A fresh reader must see only this section change. Switching
            // away and back also checks bindings on the existing dialog.
            for (const auto& id : {QString("second"), QString("first")}) {
                QVERIFY(dialog->setProperty("visible", false));
                QTRY_VERIFY(!dialog->property("visible").toBool());
                profile = id;
                const auto& values = profile == "first" ? expected : changed;
                for (auto it = values.cbegin(); it != values.cend(); ++it)
                    QVERIFY2(fresh.getValue(it.key(), defaults[it.key()]) == it.value(), qPrintable(it.key()));
                QVERIFY(QMetaObject::invokeMethod(window, "showEditor"));
                QTRY_VERIFY(dialog->property("visible").toBool());
                checkControls(content, rows, values);
            }
        }
        QCOMPARE(expected, defaults);
    }
};

QTEST_MAIN(SettingsResetTest)
#include "tst_settingsreset.moc"
