//
//  AppPresenceController.swift
//  NotifyAI
//

#if os(macOS)
import AppKit
import NotifyAIServices
import SwiftUI

/// Shows or hides the Dock icon and the app menu according to `AppPresence`.
///
/// The Dock icon and the app menu (NotifyAI, Ablage, Bearbeiten, Fenster, Hilfe …) are controlled
/// by the activation policy: `.regular` apps have both, `.accessory` apps have neither and live in
/// the menu bar only. The menu bar item itself is inserted or removed by the `MenuBarExtra` scene.
///
/// A menu-bar-only app still behaves like a normal app while one of its windows is open (the main
/// window or the settings): it is `.regular` until the last of them closes. Without that, the open
/// window would have no menus, no ⌘, and no place in the app switcher. The windows are read from
/// AppKit each time, so nothing is kept here that could get out of step.
@MainActor
enum AppPresenceController {
    static func apply(_ presence: AppPresence) {
        let isRegular = presence.showsDockIcon || hasOpenAppWindow
        let policy: NSApplication.ActivationPolicy = isRegular ? .regular : .accessory
        guard NSApp.activationPolicy() != policy else { return }
        NSApp.setActivationPolicy(policy)
        // Changing the policy deactivates the app; bring its windows back to the front,
        // otherwise the window the user is working in would disappear behind others. Going
        // back to the menu bar after the last window closed needs no window in front.
        if isRegular {
            DispatchQueue.main.async {
                NSApp.activate()
            }
        }
    }

    /// Applies the stored presence again, after a window opened or closed.
    static func windowsChanged() {
        apply(GeneralSettings.storedAppPresence())
    }

    /// Whether a normal window of the app is on screen. The floating recorder and the menu bar
    /// item's panel float above other windows and do not count.
    private static var hasOpenAppWindow: Bool {
        NSApp.windows.contains { window in
            window.isVisible && window.level == .normal && window.styleMask.contains(.titled) && !(window is NSPanel)
        }
    }
}

extension View {
    /// Shows the app menu and the Dock icon while this window is open, also when the app
    /// lives only in the menu bar (`AppPresenceController`).
    func keepsAppMenuWhileOpen() -> some View {
        onAppear { AppPresenceController.windowsChanged() }
            .onDisappear {
                // The closing window is still visible while it disappears.
                DispatchQueue.main.async { AppPresenceController.windowsChanged() }
            }
    }
}

/// Connects AppKit's application callbacks to the app.
///
/// AppKit creates the delegate itself, before the first scene. So the delegate owns what its
/// callbacks need, the app's launch state and the updater, and `NotifyAIApp` reads them from
/// it. No global state is needed to reach the app from these callbacks.
@MainActor
final class NotifyAIAppDelegate: NSObject, NSApplicationDelegate {
    let launch: AppLaunch
    /// Created with the app, independent of the database, so updates keep working even when
    /// the recovery screen is shown.
    let updater: AppUpdater

    override init() {
        let launch = AppLaunch()
        self.launch = launch
        updater = AppUpdater(deferral: launch)
        super.init()
    }

    /// Applies the presence before the first window appears, so a menu-bar-only app never
    /// flashes a Dock icon at launch. Without an environment (database recovery) the app
    /// shows its Dock icon and window, otherwise the recovery screen would be unreachable.
    func applicationWillFinishLaunching(_ notification: Notification) {
        let presence = launch.environment == nil ? .dock : GeneralSettings.storedAppPresence()
        AppPresenceController.apply(presence)
    }

    /// Closing the main window keeps the app running: in the Dock like other Mac apps, or in
    /// the menu bar, where recordings can be started and continue.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    /// Quitting during a recording finishes it first: the file is finalized, the live
    /// transcript saved and the note queued, exactly as if the user had pressed stop.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let recording = launch.environment?.services.recording, recording.isActive, recording.phase != .finishing else {
            return .terminateNow
        }
        Task {
            await recording.stop()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
#endif
