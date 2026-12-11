QT += gui qml quick quickcontrols2 network testlib
CONFIG += testcase c++17
TARGET = tst_settingsreset
OBJECTS_DIR = .settings-reset
MOC_DIR = .settings-reset
INCLUDEPATH += ../../app ../../moonlight-common-c/moonlight-common-c/src
SOURCES += tst_settingsreset.cpp ../../app/settings/steamframesettings.cpp
HEADERS += ../../app/settings/steamframesettings.h
DEFINES += GUI_PATH=\\\"$$PWD/../../app/gui\\\"
DEFINES += MOCKS_PATH=\\\"$$PWD/../qml/mocks\\\"
