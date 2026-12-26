import CoreGraphics

@main
struct RecordingExclusionsCheck {
    static let own = "app.example"
    static let notifications = RecordingExclusions.notificationCenterID
    static let widgetLayer = -2_147_483_601
    static let bannerLayer = 23

    /// What the system records: an excepted window turns around the rule of its app.
    static func records(
        _ rules: RecordingExclusions, windowID: CGWindowID, appID: String?, layer: Int = 0,
        listedApps: [String] = [own, notifications, "com.apple.finder"]
    ) -> Bool {
        let excluded = Set(listedApps.filter { rules.excludes(appID: $0) })
        let isAppRecorded = appID.map { !excluded.contains($0) } ?? true
        let isException = rules.isException(windowID: windowID, appID: appID, layer: layer, excludedAppIDs: excluded)
        return isAppRecorded != isException
    }

    static func main() {
        let cover: CGWindowID = 7, shade: CGWindowID = 8, other: CGWindowID = 9
        for includesOwnWindows in [false, true] {
            for hidesNotifications in [false, true] {
                let rules = RecordingExclusions(
                    ownAppID: includesOwnWindows ? nil : own, hidesNotifications: hidesNotifications,
                    coverIDs: [cover], hiddenIDs: [shade])
                precondition(records(rules, windowID: cover, appID: own), "the clean desktop is always recorded")
                precondition(!records(rules, windowID: shade, appID: own), "the shade around the area is never recorded")
                precondition(records(rules, windowID: other, appID: own) == includesOwnWindows)
                precondition(records(rules, windowID: other, appID: "com.apple.finder"), "other apps are recorded")
                precondition(records(rules, windowID: other, appID: nil))

                // Notification Center is recorded unless it is hidden, and its widgets always are.
                for listed in [[own, notifications], [own]] {
                    precondition(records(rules, windowID: other, appID: notifications, layer: bannerLayer,
                                         listedApps: listed) != hidesNotifications)
                    precondition(records(rules, windowID: other, appID: notifications, layer: widgetLayer,
                                         listedApps: listed), "widgets stay on the desktop")
                }
            }
        }
        print("recordings leave out banners and the shade, and keep widgets and the clean desktop")
    }
}
