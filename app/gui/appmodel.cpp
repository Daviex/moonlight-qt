#include "appmodel.h"
#include "backend/profilemanager.h"
#include "settings/streamingpreferences.h"

#include <utility>

AppModel::AppModel(QObject *parent)
    : QAbstractListModel(parent)
{
    connect(&m_BoxArtManager, &BoxArtManager::boxArtLoadComplete,
            this, &AppModel::handleBoxArtLoaded);
}

bool AppModel::frameLimiterSupported() const { return m_FrameLimiterSupported; }
bool AppModel::frameLimiterEnabled() const { return m_FrameLimiterEnabled; }
bool AppModel::virtualDisplayFrameLimiterEnabled() const { return m_VirtualDisplayFrameLimiterEnabled; }
double AppModel::frameLimiterFpsLimit() const { return m_FrameLimiterFpsLimit; }

void AppModel::updateAppListState()
{
    if (!m_Computer) return;
    QReadLocker lock(&m_Computer->lock);
    const bool loading = !m_Computer->appListFetchCompleted && m_Computer->appList.isEmpty();
    const bool unavailable = m_Computer->appListFetchFailed;
    lock.unlock();
    if (loading == m_AppListLoading && unavailable == m_AppListUnavailable) return;
    m_AppListLoading = loading;
    m_AppListUnavailable = unavailable;
    emit appListStateChanged();
}

void AppModel::updateFrameLimiterCapabilities()
{
    if (!m_Computer) return;
    // Snapshot discovery state; QML getters use only this GUI-thread cache.
    QReadLocker locker(&m_Computer->lock);
    const bool changed = m_FrameLimiterSupported != m_Computer->frameLimiterSupported ||
        m_FrameLimiterEnabled != m_Computer->frameLimiterEnabled ||
        m_VirtualDisplayFrameLimiterEnabled != m_Computer->virtualDisplayFrameLimiterEnabled ||
        m_FrameLimiterFpsLimit != m_Computer->frameLimiterFpsLimitMilliHz / 1000.0;
    m_FrameLimiterSupported = m_Computer->frameLimiterSupported;
    m_FrameLimiterEnabled = m_Computer->frameLimiterEnabled;
    m_VirtualDisplayFrameLimiterEnabled = m_Computer->virtualDisplayFrameLimiterEnabled;
    m_FrameLimiterFpsLimit = m_Computer->frameLimiterFpsLimitMilliHz / 1000.0;
    locker.unlock();
    if (changed) emit frameLimiterChanged();
}

void AppModel::initialize(ComputerManager* computerManager, int computerIndex, bool showHiddenGames)
{
    if (!computerManager) {
        return;
    }
    m_ComputerManager = computerManager;
    connect(m_ComputerManager, &ComputerManager::computerStateChanged,
            this, &AppModel::handleComputerStateChanged);
    connect(m_ComputerManager, &ComputerManager::hostRemoved,
            this, &AppModel::handleHostRemoved);
    connect(ProfileManager::get(), &ProfileManager::activeProfileAboutToChange,
            this, &AppModel::invalidateComputer);

    const auto computers = m_ComputerManager->getComputers();
    if (computerIndex < 0 || computerIndex >= computers.count()) {
        return;
    }
    m_Computer = computers.at(computerIndex);
    connect(StreamingPreferences::get(), &StreamingPreferences::appVideoOverridesChanged, this,
            [this](const QString& hostUuid, int appId) {
        if (!m_Computer || m_Computer->uuid != hostUuid) return;
        const int row = indexOfApp(appId);
        if (row >= 0) emit dataChanged(index(row), index(row), {CustomStreamingSettingsRole});
    });
    m_CurrentGameId = m_Computer->currentGameId;
    m_ShowHiddenGames = showHiddenGames;

    updateAppList(m_Computer->appList);
    updateAppListState();
    updateFrameLimiterCapabilities();
    updateSleepAction();
    const QString uuid = m_Computer->uuid;
    connect(m_ComputerManager, &ComputerManager::hostSleepCompleted, this,
            [this, uuid](const QString& completedUuid, const QString& error) {
        if (m_Computer && completedUuid == uuid) emit hostSleepCompleted(error);
    });
}

int AppModel::getRunningAppId()
{
    return m_CurrentGameId;
}

QString AppModel::getRunningAppName()
{
    if (m_CurrentGameId != 0) {
        for (int i = 0; i < m_AllApps.count(); i++) {
            if (m_AllApps[i].id == m_CurrentGameId) {
                return m_AllApps[i].name;
            }
        }
    }

    return nullptr;
}

Session* AppModel::createSessionForApp(int appIndex)
{
    // The synthetic power row must never construct a streaming Session.
    if (!m_Computer || appIndex < 0 || appIndex >= m_VisibleApps.count()) return nullptr;
    NvApp app = m_VisibleApps.at(appIndex);

    auto preferences = GameStreamingSettings::resolve(*StreamingPreferences::get(),
        m_ComputerManager->profileId(), m_Computer->uuid, app.id);
    auto* session = new Session(m_Computer, app, preferences.get());
    auto* globalPreferences = StreamingPreferences::get();
    const auto uuid = m_Computer->uuid;
    const auto profileId = m_ComputerManager->profileId();
    // Count a game only after connection succeeds, and never write a launch
    // from a retiring profile into the next profile's recent history.
    connect(session, &Session::connectionStarted, globalPreferences,
            [globalPreferences, uuid, profileId, appId = app.id]() {
        if (ProfileManager::get()->activeProfileId() == profileId) {
            globalPreferences->recordUiPlay(uuid, appId);
        }
    });
    return session;
}

int AppModel::indexOfApp(int appId) const
{
    for (int i = 0; i < m_VisibleApps.count(); ++i) {
        if (m_VisibleApps[i].id == appId) return i;
    }
    return -1;
}

QString AppModel::steamFrameHostCheck() const
{
    if (!m_Computer) return tr("Select a paired PC first.");
    // Use the current poll snapshot. An optional capability must never block
    // launch or trigger a synchronous network request from the UI thread.
    QReadLocker lock(&m_Computer->lock);
    if (m_Computer->state != NvComputer::CS_ONLINE || m_Computer->pairState != NvComputer::PS_PAIRED)
        return tr("Wait for the paired PC to come online.");
    QStringList lines;
    lines << ((m_Computer->serverCodecModeSupport & SCM_HEVC) ?
                  tr("The PC advertises HEVC.") : tr("The PC does not advertise HEVC. Use Automatic or H.264."));
    using Display = NvComputer::VirtualDisplayState;
    switch (m_Computer->virtualDisplayState) {
    case Display::Ready: lines << tr("Virtual display driver ready."); break;
    case Display::NotReady: lines << tr("The virtual display driver is not ready."); break;
    case Display::Unsupported: lines << tr("Virtual displays are unsupported."); break;
    case Display::Unknown: lines << tr("Virtual display status not reported."); break;
    }
    const auto permissions = m_Computer->clientPermissions;
    if (permissions < 0) lines << tr("The PC does not report individual client permissions.");
    else {
        // Apollo and Vibepollo PERM bits for this paired client.
        QStringList missing;
        if (!(permissions & 0x04000000)) missing << tr("launch apps");
        if (!(permissions & 0x02000000)) missing << tr("view streams");
        if (!(permissions & 0x00000100)) missing << tr("gamepad");
        if (!(permissions & 0x00000800)) missing << tr("mouse");
        if (!(permissions & 0x00001000)) missing << tr("keyboard");
        lines << (missing.isEmpty() ? tr("Launching, viewing and gamepad, mouse and keyboard input are allowed.") :
                  tr("In the host's Clients page, review the disabled permissions for this headset (%1).").arg(missing.join(", ")));
    }
    return lines.join("\n\n");
}

GameStreamingSettings* AppModel::createGameSettings(int appId)
{
    if (!m_Computer || indexOfApp(appId) < 0) return nullptr;
    auto editor = new GameStreamingSettings(m_ComputerManager->profileId(), m_Computer->uuid, appId, this);
    const auto hostUuid = m_Computer->uuid;
    connect(m_ComputerManager, &ComputerManager::hostRemoved, editor, [editor, hostUuid](const QString& uuid) {
        if (uuid == hostUuid) editor->invalidate();
    });
    return editor;
}

bool AppModel::removeGameSettings(int appId)
{
    const int row = indexOfApp(appId);
    if (!m_Computer || row < 0) return false;
    return GameStreamingSettings::remove(m_ComputerManager->profileId(), m_Computer->uuid, appId);
}

int AppModel::getDirectLaunchAppIndex()
{
    for (int i = 0; i < m_VisibleApps.count(); i++) {
        if (m_VisibleApps[i].directLaunch) {
            return i;
        }
    }

    return -1;
}

int AppModel::rowCount(const QModelIndex &parent) const
{
    // For list models only the root node (an invalid parent) should return the list's size. For all
    // other (valid) parents, rowCount() should return 0 so that it does not become a tree model.
    if (parent.isValid())
        return 0;

    return m_VisibleApps.count() + (m_SleepActionVisible ? 1 : 0);
}

QVariant AppModel::data(const QModelIndex &index, int role) const
{
    if (!m_Computer || !index.isValid() || index.row() < 0 || index.row() >= rowCount(QModelIndex()))
        return QVariant();

    if (index.row() == m_VisibleApps.count() && m_SleepActionVisible) {
        switch (role) {
        case NameRole: return tr("Put PC to Sleep");
        case BoxArtRole: return QUrl("qrc:/res/no_app_image.png");
        case SleepActionRole: return true;
        case AppIdRole: return 0; // No real app ID; never sent to a host.
        case RunningRole: case HiddenRole: case DirectLaunchRole: case AppCollectorGameRole:
        case CustomStreamingSettingsRole: return false;
        default: return QVariant();
        }
    }
    if (index.row() < 0 || index.row() >= m_VisibleApps.count()) return QVariant();
    NvApp app = m_VisibleApps.at(index.row());

    switch (role)
    {
    case NameRole:
        return app.name;
    case RunningRole:
        return m_Computer->currentGameId == app.id;
    case BoxArtRole:
        // FIXME: const-correctness
        return const_cast<BoxArtManager&>(m_BoxArtManager).loadBoxArt(m_Computer, app);
    case HiddenRole:
        return app.hidden;
    case AppIdRole:
        return app.id;
    case DirectLaunchRole:
        return app.directLaunch;
    case AppCollectorGameRole:
        return app.isAppCollectorGame;
    case CustomStreamingSettingsRole:
        return !GameStreamingSettings::load(m_ComputerManager->profileId(), m_Computer->uuid, app.id).isEmpty();
    case SleepActionRole:
        return false;
    default:
        return QVariant();
    }
}

QHash<int, QByteArray> AppModel::roleNames() const
{
    QHash<int, QByteArray> names;

    names[NameRole] = "name";
    names[RunningRole] = "running";
    names[BoxArtRole] = "boxart";
    names[HiddenRole] = "hidden";
    names[AppIdRole] = "appid";
    names[DirectLaunchRole] = "directLaunch";
    names[AppCollectorGameRole] = "appCollectorGame";
    names[CustomStreamingSettingsRole] = "customStreamingSettings";
    names[SleepActionRole] = "sleepAction";

    return names;
}

void AppModel::quitRunningApp()
{
    if (m_Computer) {
        m_ComputerManager->quitRunningApp(m_Computer);
    }
}

void AppModel::updateSleepAction()
{
    if (!m_Computer) return;
    QReadLocker lock(&m_Computer->lock);
    const bool available = m_Computer->sleepActionSupportedAndAllowed;
    lock.unlock(); // Model notifications can re-enter UI/backend code.
    if (available != m_HostSleepAvailable) {
        m_HostSleepAvailable = available;
        emit hostSleepAvailableChanged();
    }
    const bool visible = available && m_IncludeHostActions;
    if (visible == m_SleepActionVisible) return;
    const int row = m_VisibleApps.count();
    if (visible) beginInsertRows(QModelIndex(), row, row);
    else beginRemoveRows(QModelIndex(), row, row);
    m_SleepActionVisible = visible;
    if (visible) endInsertRows();
    else endRemoveRows();
}

void AppModel::requestHostSleep()
{
    if (!m_Computer || !m_HostSleepAvailable || !m_ComputerManager->requestHostSleep(m_Computer))
        emit hostSleepCompleted(tr("Sleep is unavailable or a request is already pending."));
}

bool AppModel::isAppCurrentlyVisible(const NvApp& app)
{
    for (const NvApp& visibleApp : std::as_const(m_VisibleApps)) {
        if (app.id == visibleApp.id) {
            return true;
        }
    }

    return false;
}

QVector<NvApp> AppModel::getVisibleApps(const QVector<NvApp>& appList)
{
    QVector<NvApp> visibleApps;

    for (const NvApp& app : appList) {
        // Don't immediately hide games that were previously visible. This
        // allows users to easily uncheck the "Hide App" checkbox if they
        // check it by mistake.
        if (m_ShowHiddenGames || !app.hidden || isAppCurrentlyVisible(app)) {
            visibleApps.append(app);
        }
    }

    return visibleApps;
}

void AppModel::updateAppList(QVector<NvApp> newList)
{
    m_AllApps = newList;

    QVector<NvApp> newVisibleList = getVisibleApps(newList);

    // Process removals and updates first
    for (int i = 0; i < m_VisibleApps.count(); i++) {
        const NvApp& existingApp = m_VisibleApps.at(i);

        bool found = false;
        for (const NvApp& newApp : std::as_const(newVisibleList)) {
            if (existingApp.id == newApp.id) {
                // If the data changed, update it in our list
                if (existingApp != newApp) {
                    m_VisibleApps.replace(i, newApp);
                    emit dataChanged(createIndex(i, 0), createIndex(i, 0));
                }

                found = true;
                break;
            }
        }

        if (!found) {
            beginRemoveRows(QModelIndex(), i, i);
            m_VisibleApps.removeAt(i);
            endRemoveRows();
            i--;
        }
    }

    // Process additions now
    for (const NvApp& newApp : std::as_const(newVisibleList)) {
        int insertionIndex = m_VisibleApps.size();
        bool found = false;

        for (int i = 0; i < m_VisibleApps.count(); i++) {
            const NvApp& existingApp = m_VisibleApps.at(i);

            if (existingApp.id == newApp.id) {
                found = true;
                break;
            }
            else if (existingApp.name.toLower() > newApp.name.toLower()) {
                insertionIndex = i;
                break;
            }
        }

        if (!found) {
            beginInsertRows(QModelIndex(), insertionIndex, insertionIndex);
            m_VisibleApps.insert(insertionIndex, newApp);
            endInsertRows();
        }
    }

    Q_ASSERT(newVisibleList == m_VisibleApps);
}

void AppModel::setAppHidden(int appIndex, bool hidden)
{
    if (!m_Computer || appIndex < 0 || appIndex >= m_VisibleApps.count()) {
        return;
    }
    int appId = m_VisibleApps.at(appIndex).id;

    {
        QWriteLocker lock(&m_Computer->lock);

        for (NvApp& app : m_Computer->appList) {
            if (app.id == appId) {
                app.hidden = hidden;
                break;
            }
        }
    }

    m_ComputerManager->clientSideAttributeUpdated(m_Computer);
}

void AppModel::setAppDirectLaunch(int appIndex, bool directLaunch)
{
    if (!m_Computer || appIndex < 0 || appIndex >= m_VisibleApps.count()) {
        return;
    }
    int appId = m_VisibleApps.at(appIndex).id;

    {
        QWriteLocker lock(&m_Computer->lock);

        for (NvApp& app : m_Computer->appList) {
            if (directLaunch) {
                // We must clear direct launch from all other apps
                // to set it on the new app.
                app.directLaunch = app.id == appId;
            }
            else if (app.id == appId) {
                // If we're clearing direct launch, we're done once we
                // find our matching app ID.
                app.directLaunch = false;
                break;
            }
        }
    }

    m_ComputerManager->clientSideAttributeUpdated(m_Computer);
}

void AppModel::handleHostRemoved(const QString& uuid)
{
    if (!m_Computer || m_Computer->uuid != uuid) {
        return;
    }
    invalidateComputer();
}

void AppModel::invalidateComputer()
{
    if (!m_Computer) {
        return;
    }

    // A popped QML page can outlive its host until deferred destruction.
    m_BoxArtManager.stop();
    beginResetModel();
    m_Computer = nullptr;
    m_CurrentGameId = 0;
    m_SleepActionVisible = false;
    m_HostSleepAvailable = false;
    m_AppListLoading = false;
    m_AppListUnavailable = false;
    m_VisibleApps.clear();
    m_AllApps.clear();
    m_FrameLimiterSupported = false;
    m_FrameLimiterEnabled = false;
    m_VirtualDisplayFrameLimiterEnabled = false;
    m_FrameLimiterFpsLimit = 0;
    endResetModel();
    emit frameLimiterChanged();
    emit hostSleepAvailableChanged();
    emit appListStateChanged();
    emit computerLost();
}

void AppModel::handleComputerStateChanged(NvComputer* computer)
{
    // Ignore updates for computers that aren't ours
    if (!m_Computer || computer != m_Computer) {
        return;
    }

    updateAppListState();
    updateFrameLimiterCapabilities();
    updateSleepAction();

    // If the computer has gone offline or we've been unpaired,
    // signal the UI so we can go back to the PC view.
    if (m_Computer->state == NvComputer::CS_OFFLINE ||
            m_Computer->pairState == NvComputer::PS_NOT_PAIRED) {
        emit computerLost();
        return;
    }

    // First, process additions/removals from the app list. This
    // is required because the new game may now be running, so
    // we can't check that first.
    if (computer->appList != m_AllApps) {
        updateAppList(computer->appList);
    }

    // Finally, process changes to the active app
    if (computer->currentGameId != m_CurrentGameId) {
        // First, invalidate the running state of newly running game
        for (int i = 0; i < m_VisibleApps.count(); i++) {
            if (m_VisibleApps[i].id == computer->currentGameId) {
                emit dataChanged(createIndex(i, 0),
                                 createIndex(i, 0),
                                 QVector<int>() << RunningRole);
                break;
            }
        }

        // Next, invalidate the running state of the old game (if it exists)
        if (m_CurrentGameId != 0) {
            for (int i = 0; i < m_VisibleApps.count(); i++) {
                if (m_VisibleApps[i].id == m_CurrentGameId) {
                    emit dataChanged(createIndex(i, 0),
                                     createIndex(i, 0),
                                     QVector<int>() << RunningRole);
                    break;
                }
            }
        }

        // Now update our internal state
        m_CurrentGameId = m_Computer->currentGameId;
    }
}

void AppModel::handleBoxArtLoaded(NvComputer* computer, NvApp app, QUrl image)
{
    if (!m_Computer || computer != m_Computer) {
        return;
    }

    int index = m_VisibleApps.indexOf(app);

    // Make sure we're not delivering a callback to an app that's already been removed
    if (index >= 0) {
        // Let our view know the box art data has changed for this app
        emit dataChanged(createIndex(index, 0),
                         createIndex(index, 0),
                         QVector<int>() << BoxArtRole);
        emit artworkAvailable(app.id, image);
    }
    else {
        qWarning() << "App not found for box art callback:" << app.name;
    }
}

void AppModel::setIncludeHostActions(bool include)
{
    if (m_IncludeHostActions == include) return;
    m_IncludeHostActions = include;
    if (m_Computer) updateSleepAction();
}

QVariantMap AppModel::get(int appIndex) const
{
    QVariantMap result;
    if (appIndex < 0 || appIndex >= m_VisibleApps.size()) return result;
    const auto roles = roleNames();
    for (auto it = roles.cbegin(); it != roles.cend(); ++it)
        result.insert(QString::fromUtf8(it.value()), data(index(appIndex), it.key()));
    return result;
}
