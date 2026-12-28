import DeviceActivity

/// iOS can deliver events late or while stopping a previous schedule. Always
/// reconcile the current plan in the shared container instead of toggling blindly.
final class FocusActivityMonitor: DeviceActivityMonitor {
    override func intervalDidStart(for activity: DeviceActivityName) {
        super.intervalDidStart(for: activity)
        FocusShieldStore.receive(activity.rawValue)
    }

    override func intervalWillEndWarning(for activity: DeviceActivityName) {
        super.intervalWillEndWarning(for: activity)
        FocusShieldStore.receive(activity.rawValue)
    }

    override func intervalDidEnd(for activity: DeviceActivityName) {
        super.intervalDidEnd(for: activity)
        FocusShieldStore.receive(activity.rawValue)
    }
}
