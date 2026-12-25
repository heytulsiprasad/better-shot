//
//  RecordingExclusions.swift
//  BetterShot
//
//  Which windows a display or area recording leaves out.
//

import CoreGraphics

/// ScreenCaptureKit leaves out whole apps and turns the rule around for single windows: an excepted
/// window of such an app is recorded, and an excepted window of any other app is left out.
nonisolated struct RecordingExclusions: Sendable {
    /// Shows the notification banners, and also the widgets on the desktop.
    static let notificationCenterID = "com.apple.notificationcenterui"

    /// BetterShot, unless its windows belong in recordings.
    var ownAppID: String?
    var hidesNotifications = false
    /// BetterShot windows that are recorded either way: they show the clean desktop.
    var coverIDs: Set<CGWindowID> = []
    /// BetterShot windows that are never recorded.
    var hiddenIDs: Set<CGWindowID> = []

    func excludes(appID: String) -> Bool {
        appID == ownAppID || (hidesNotifications && appID == Self.notificationCenterID)
    }

    /// `excludedAppIDs` are the apps that the filter really leaves out. Notification Center can be
    /// missing there, because the system lists it only when it has a window.
    func isException(
        windowID: CGWindowID, appID: String?, layer: Int, excludedAppIDs: Set<String>
    ) -> Bool {
        let isAppExcluded = appID.map(excludedAppIDs.contains) ?? false
        if coverIDs.contains(windowID) { return isAppExcluded }
        if hiddenIDs.contains(windowID) { return !isAppExcluded }
        guard hidesNotifications, appID == Self.notificationCenterID else { return false }
        // Widgets lie far below the normal windows, banners above them.
        let isBanner = layer >= 0
        return isBanner != isAppExcluded
    }
}
