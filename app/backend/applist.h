#pragma once

#include "nvapp.h"

#include <QHash>
#include <QVector>

#include <algorithm>
#include <utility>

namespace AppList {
// Preserve the existing stable Unicode lowercase ordering, including ties,
// without allocating two lowercase strings on each sort comparison.
inline void sort(QVector<NvApp>& apps)
{
    struct Key { QString title; int row; };
    QVector<Key> keys;
    keys.reserve(apps.size());
    for (int i = 0; i < apps.size(); ++i)
        keys.append(Key{apps.at(i).name.toLower(), i});
    const auto less = [](const Key& a, const Key& b) { return a.title < b.title; };
    if (std::is_sorted(keys.cbegin(), keys.cend(), less)) return;
    std::stable_sort(keys.begin(), keys.end(), less);
    QVector<NvApp> sorted;
    sorted.reserve(apps.size());
    for (const Key& key : std::as_const(keys)) sorted.append(apps.at(key.row));
    apps.swap(sorted);
}

inline bool merge(QVector<NvApp>& current, QVector<NvApp> incoming)
{
    if (current == incoming) return false;

    // The host may return its own order and omit client-only flags on every
    // poll. Match by ID once, then compare the normalized result before
    // notifying the UI or scheduling a settings write.
    QHash<int, const NvApp*> previous;
    previous.reserve(current.size());
    for (const auto& app : std::as_const(current)) previous.insert(app.id, &app);
    for (auto& app : incoming) {
        if (const auto* old = previous.value(app.id)) {
            app.hidden = old->hidden;
            app.directLaunch = old->directLaunch;
        }
    }
    sort(incoming);
    if (current == incoming) return false;
    current.swap(incoming);
    return true;
}
}
