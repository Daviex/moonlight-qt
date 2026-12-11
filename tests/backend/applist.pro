TEMPLATE = app
TARGET = tst_applist
QT = core testlib
CONFIG += console testcase c++17
CONFIG -= app_bundle
INCLUDEPATH += $$PWD/../../app
SOURCES += $$PWD/tst_applist.cpp
HEADERS += $$PWD/../../app/backend/applist.h $$PWD/../../app/gui/visibleappmodel.h
