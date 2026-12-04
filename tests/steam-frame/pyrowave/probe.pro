TEMPLATE = app
TARGET = moonlight-pyrowave-probe
CONFIG -= qt
CONFIG += console c++17 release

INCLUDEPATH += $$PWD/../../../packaging/steam-frame
SOURCES += $$PWD/probe.c $$PWD/benchmark.cpp
LIBS += -L$$OUT_PWD/.. -lmlxr_pyrowave -lvulkan -ldl -pthread
PRE_TARGETDEPS += $$OUT_PWD/../libmlxr_pyrowave.a
