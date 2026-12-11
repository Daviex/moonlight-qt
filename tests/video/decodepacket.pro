TEMPLATE = app
TARGET = tst_decodepacket
CONFIG += console c++17 testcase link_pkgconfig
CONFIG -= app_bundle qt
PKGCONFIG += libavcodec libavutil
INCLUDEPATH += ../../app
SOURCES += tst_decodepacket.cpp
