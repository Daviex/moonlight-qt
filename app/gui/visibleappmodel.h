#pragma once

#include "backend/nvapp.h"

#include <QAbstractListModel>
#include <QSet>
#include <QVector>

#include <utility>

// Keep list reconciliation independent of host connections and streaming.
// The optional host action lives after these rows in AppModel.
class VisibleAppModel : public QAbstractListModel
{
protected:
    using QAbstractListModel::QAbstractListModel;

    void updateVisibleApps(const QVector<NvApp>& sortedApps, bool showHidden)
    {
        QSet<int> previous;
        previous.reserve(m_VisibleApps.size());
        for (const auto& app : std::as_const(m_VisibleApps)) previous.insert(app.id);

        QVector<NvApp> next;
        next.reserve(sortedApps.size());
        QSet<int> incoming;
        incoming.reserve(sortedApps.size());
        for (const auto& app : sortedApps) {
            // A just-hidden game stays on this page so the user can undo it.
            if (!showHidden && app.hidden && !previous.contains(app.id)) continue;
            if (incoming.contains(app.id)) continue;
            incoming.insert(app.id);
            next.append(app);
        }

        // Remove contiguous ranges back to front to preserve earlier indices.
        for (int end = m_VisibleApps.size(); end > 0;) {
            if (incoming.contains(m_VisibleApps.at(end - 1).id)) {
                --end;
                continue;
            }
            int first = end - 1;
            while (first && !incoming.contains(m_VisibleApps.at(first - 1).id)) --first;
            beginRemoveRows({}, first, end - 1);
            m_VisibleApps.remove(first, end - first);
            endRemoveRows();
            end = first;
        }

        // The backend already sorted the catalogue. In particular, publish
        // the entire first page in one insertion instead of searching and
        // notifying both views for every title.
        for (int row = 0; row < next.size();) {
            const auto& app = next.at(row);
            if (!previous.contains(app.id)) {
                const int first = row++;
                while (row < next.size() && !previous.contains(next.at(row).id)) ++row;
                beginInsertRows({}, first, row - 1);
                if (first == 0 && row == next.size()) {
                    m_VisibleApps = next;
                } else {
                    m_VisibleApps.insert(first, row - first, NvApp());
                    for (int i = first; i < row; ++i) m_VisibleApps[i] = next.at(i);
                }
                endInsertRows();
                continue;
            }
            if (m_VisibleApps.at(row).id != app.id) {
                // A renamed title or a changed tie order moved an existing
                // row. Keep persistent indices attached to their app IDs.
                int from = row + 1;
                while (m_VisibleApps.at(from).id != app.id) ++from;
                beginMoveRows({}, from, from, {}, row);
                m_VisibleApps.move(from, row);
                endMoveRows();
            }
            if (m_VisibleApps.at(row) != app) {
                m_VisibleApps[row] = app;
                emit dataChanged(index(row), index(row));
            }
            ++row;
        }
        Q_ASSERT(next == m_VisibleApps);
    }

    QVector<NvApp> m_VisibleApps;
};
