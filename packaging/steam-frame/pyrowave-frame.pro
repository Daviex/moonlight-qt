TEMPLATE = lib
TARGET = mlxr_pyrowave
CONFIG -= qt
CONFIG += staticlib c++17 release warn_off
DEFINES += NDEBUG

ROOT = $$clean_path($$PWD/../..)
include($$ROOT/pyrowave/pyrowave.pri)
include($$ROOT/pyrowave/compression/compression.pri)
INCLUDEPATH += $$ROOT/app/streaming/video/pyrowave
SOURCES += $$PWD/pyrowave-frame.cpp $$ROOT/app/streaming/video/pyrowave/pyrowaveframing.cpp
HEADERS += $$PWD/pyrowave-frame.h
