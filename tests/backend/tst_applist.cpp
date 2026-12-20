#include "backend/applist.h"
#include "gui/visibleappmodel.h"

#include <QtTest>
#include <QAbstractItemModelTester>

namespace {
NvApp game(int id, const QString& name, bool hidden = false, bool direct = false)
{
    NvApp app;
    app.id = id;
    app.name = name;
    app.hidden = hidden;
    app.directLaunch = direct;
    return app;
}

class Library : public VisibleAppModel
{
public:
    using VisibleAppModel::updateVisibleApps;
    using VisibleAppModel::m_VisibleApps;
    int rowCount(const QModelIndex& parent = {}) const override
    {
        return parent.isValid() ? 0 : m_VisibleApps.size() + 1; // Synthetic host action.
    }
    QVariant data(const QModelIndex& index, int role) const override
    {
        if (!index.isValid() || role != Qt::DisplayRole) return {};
        return index.row() == m_VisibleApps.size() ? 0 : m_VisibleApps.at(index.row()).id;
    }
};
}

class AppListTest : public QObject
{
    Q_OBJECT
private slots:
    void normalizePoll()
    {
        QVector<NvApp> local{game(2, "alpha", true), game(1, "ALPHA", false, true), game(3, "Zoo")};
        const auto initial = local;
        QVERIFY(!AppList::merge(local, {game(3, "Zoo"), game(2, "alpha"), game(1, "ALPHA")}));
        QVERIFY(local == initial);
        QVERIFY(AppList::merge(local, {game(1, "Beta"), game(4, "Aardvark"), game(2, "alpha")}));
        QVERIFY((local == QVector<NvApp>{game(4, "Aardvark"), game(2, "alpha", true),
                                         game(1, "Beta", false, true)}));
        QVERIFY(!AppList::merge(local, local));
    }

    void batchOpen()
    {
        Library model;
        QSignalSpy inserted(&model, &QAbstractItemModel::rowsInserted);
        QSignalSpy changed(&model, &QAbstractItemModel::dataChanged);
        QVector<NvApp> games;
        for (int i = 1; i <= 5000; ++i) games.append(game(i, QString::number(10000 + i)));
        model.updateVisibleApps(games, false);
        QCOMPARE(inserted.size(), 1);
        QCOMPARE(inserted.first().at(1).toInt(), 0);
        QCOMPARE(inserted.first().at(2).toInt(), 4999);
        games[499].hidden = true;
        model.updateVisibleApps(games, false);
        QCOMPARE(inserted.size(), 1);
        QCOMPARE(changed.size(), 1);
        QVERIFY(model.m_VisibleApps == games);
    }

    void incrementalChanges()
    {
        Library model;
        QAbstractItemModelTester tester(&model, QAbstractItemModelTester::FailureReportingMode::QtTest);
        QPersistentModelIndex sleep(model.index(0));
        model.updateVisibleApps({game(8, "Hidden", true)}, false);
        QCOMPARE(model.rowCount(), 1);
        model.updateVisibleApps({game(1, "A"), game(2, "B"), game(3, "C"), game(4, "D")}, false);
        QPersistentModelIndex retained(model.index(3));
        model.updateVisibleApps({game(5, "0"), game(4, "A1"), game(1, "A2", true),
                                 game(6, "B"), game(7, "C"), game(8, "Hidden", true)}, false);
        QCOMPARE(retained.row(), 1);
        QCOMPARE(retained.data().toInt(), 4);
        QCOMPARE(sleep.row(), 5);
        QCOMPARE(sleep.data().toInt(), 0);
        QVERIFY(model.m_VisibleApps.at(2).hidden);
        model.updateVisibleApps({game(8, "Hidden", true)}, true);
        QCOMPARE(sleep.row(), 1);
        QVERIFY(!retained.isValid());
        model.updateVisibleApps({}, false);
        QCOMPARE(sleep.row(), 0);
    }
};

QTEST_GUILESS_MAIN(AppListTest)
#include "tst_applist.moc"
