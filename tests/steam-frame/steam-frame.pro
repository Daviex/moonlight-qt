QT += qml network testlib
CONFIG += testcase c++17
TARGET = tst_steamframehandoff
INCLUDEPATH += ../../app ../../moonlight-common-c/moonlight-common-c/src
LIBS += -lcrypto
SOURCES += tst_steamframehandoff.cpp \
    ../../app/settings/steamframesettings.cpp \
    ../../app/streaming/steamframehandoff.cpp \
    ../../app/backend/identitymanager.cpp \
    ../../app/backend/nvaddress.cpp \
    ../../app/settings/streamingpreferences.cpp \
    ../../app/streaming/vrrratepolicy.cpp \
    ../../app/diagnostics/diagnosticcapture.cpp \
    ../../app/diagnostics/diagnosticzip.cpp
HEADERS += ../../app/settings/streamingpreferences.h ../../app/settings/steamframesettings.h
