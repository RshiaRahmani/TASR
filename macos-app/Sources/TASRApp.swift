import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    var onLaunch: (() -> Void)?
    var onTerminate: (() -> Void)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        onLaunch?()
    }

    func applicationWillTerminate(_ notification: Notification) {
        onTerminate?()
    }
}

@main
struct TASRApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var appState = AppState()

    var body: some Scene {
        MenuBarExtra {
            MenuBarView(state: appState)
                .onAppear {
                    appState.bootstrapIfNeeded()
                }
        } label: {
            Image(systemName: appState.state.isRecording ? "waveform.circle.fill" : "mic.fill")
                .symbolRenderingMode(.hierarchical)
        }
        .menuBarExtraStyle(.window)
    }

    init() {
        let state = _appState.wrappedValue
        appDelegate.onLaunch = {
            Task { @MainActor in
                state.bootstrapIfNeeded()
            }
        }
        appDelegate.onTerminate = {
            Task { @MainActor in
                state.shutdown()
            }
        }
    }
}
