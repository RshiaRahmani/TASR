import AVFoundation
import ApplicationServices
import AppKit
import Combine
import Foundation

@MainActor
final class AppState: ObservableObject {
    @Published var state: DictationState = .initializing
    @Published var selectedShortcut: ShortcutOption {
        didSet {
            UserDefaults.standard.set(selectedShortcut.rawValue, forKey: "tasr.shortcut")
            HotKeyManager.shared.register(shortcut: selectedShortcut)
        }
    }
    @Published var autoPaste: Bool {
        didSet {
            UserDefaults.standard.set(autoPaste, forKey: "tasr.autoPaste")
        }
    }

    @Published var detectedLanguage: String? = nil
    @Published var liveCommitted: String = ""
    @Published var livePartial: String = ""
    @Published var audioLevel: Float = 0
    @Published var history: [TranscriptItem] = []
    @Published var hasAccessibilityPermission: Bool = false

    private let modelId = "en-fa"
    private let client = TinyASRClient()
    private let recorder = AudioRecorder()
    private var overlay: OverlayWindowController?
    private var hideWorkItem: DispatchWorkItem?
    private var didStart = false
    private var hasShownLaunchToast = false

    init() {
        let savedShortcut = UserDefaults.standard.string(forKey: "tasr.shortcut")
            .flatMap(ShortcutOption.init(rawValue:)) ?? .optionSpace
        let savedAutoPaste = UserDefaults.standard.object(forKey: "tasr.autoPaste") as? Bool ?? true

        self.selectedShortcut = savedShortcut
        self.autoPaste = savedAutoPaste
        self.history = Self.loadHistory()
        self.hasAccessibilityPermission = AXIsProcessTrusted()
        self.overlay = OverlayWindowController(appState: self)

        configureCallbacks()
    }

    var activeLanguageBadge: String {
        guard let code = detectedLanguage?.lowercased(), !code.isEmpty else {
            return "AUTO"
        }
        return code.uppercased()
    }

    var isLiveTextRTL: Bool {
        let sample = liveCommitted.isEmpty ? livePartial : liveCommitted
        if !sample.isEmpty {
            return Self.containsPersianOrArabic(sample)
        }
        return detectedLanguage?.lowercased() == "fa"
    }

    static func containsPersianOrArabic(_ text: String) -> Bool {
        for scalar in text.unicodeScalars {
            if (0x0600...0x06FF).contains(scalar.value)
                || (0x0750...0x077F).contains(scalar.value)
                || (0xFB50...0xFDFF).contains(scalar.value)
                || (0xFE70...0xFEFF).contains(scalar.value)
            {
                return true
            }
        }
        return false
    }

    func bootstrapIfNeeded() {
        guard !didStart else { return }
        didStart = true

        HotKeyManager.shared.onMainHotKey = { [weak self] in
            self?.toggleDictation()
        }
        HotKeyManager.shared.onEscapeHotKey = { [weak self] in
            self?.cancelDictation()
        }
        HotKeyManager.shared.register(shortcut: selectedShortcut)

        startBackend()
    }

    func shutdown() {
        recorder.stop()
        HotKeyManager.shared.unregisterEscape()
        HotKeyManager.shared.unregisterMain()
        client.stop()
    }

    func refreshAccessibilityStatus() {
        hasAccessibilityPermission = AXIsProcessTrusted()
    }

    func requestAccessibilityPermission() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            self?.refreshAccessibilityStatus()
        }
    }

    func toggleDictation() {
        switch state {
        case .recording:
            stopDictation()
        case .idle, .done, .error:
            startDictation()
        case .loading:
            overlay?.show()
            scheduleHide(after: 1.8)
        case .initializing:
            overlay?.show()
            scheduleHide(after: 1.8)
        case .finishing:
            break
        }
    }

    func startDictation() {
        hideWorkItem?.cancel()
        checkMicrophonePermission { [weak self] granted in
            guard let self else { return }
            if !granted {
                self.state = .error("Microphone access denied")
                self.overlay?.show()
                self.scheduleHide(after: 2.5)
                return
            }

            self.detectedLanguage = nil
            self.liveCommitted = ""
            self.livePartial = ""
            self.audioLevel = 0
            self.client.startStream(language: "auto")

            do {
                try self.recorder.start()
                self.state = .recording
                HotKeyManager.shared.registerEscape()
                self.overlay?.show()
            } catch {
                self.client.cancelStream()
                self.state = .error("Mic error: \(error.localizedDescription)")
                self.overlay?.show()
                self.scheduleHide(after: 3.0)
            }
        }
    }

    func stopDictation() {
        guard state.isRecording else { return }
        HotKeyManager.shared.unregisterEscape()
        state = .finishing
        recorder.stop()
        client.stopStream()
    }

    func cancelDictation() {
        guard state.isRecording else { return }
        HotKeyManager.shared.unregisterEscape()
        recorder.stop()
        client.cancelStream()
        liveCommitted = ""
        livePartial = ""
        detectedLanguage = nil
        audioLevel = 0
        state = .idle
        overlay?.hide(animated: true)
    }

    func copyToClipboard(_ text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
    }

    func clearHistory() {
        history.removeAll()
        Self.saveHistory(history)
    }

    private func startBackend() {
        state = .loading("EN/FA")
        do {
            try client.start(initialModel: modelId, threads: 2)
        } catch {
            state = .error(error.localizedDescription)
            overlay?.show()
        }
    }

    private func configureCallbacks() {
        recorder.onAudioChunk = { [weak self] data in
            self?.client.sendAudio(data)
        }

        recorder.onAudioLevel = { [weak self] level in
            DispatchQueue.main.async {
                self?.audioLevel = level
            }
        }

        client.onEvent = { [weak self] event in
            self?.handleEvent(event)
        }

        client.onTermination = { [weak self] status in
            guard let self else { return }
            self.recorder.stop()
            HotKeyManager.shared.unregisterEscape()
            self.state = .error("STT worker stopped (\(status))")
        }
    }

    private func handleEvent(_ event: HelperEvent) {
        switch event.type {
        case "status":
            if event.state == "loading" {
                state = .loading("EN/FA")
            }
        case "ready":
            state = .idle
            if !hasShownLaunchToast {
                hasShownLaunchToast = true
                state = .done("Ready · \(selectedShortcut.label)")
                overlay?.show()
                scheduleHide(after: 1.8)
            }
        case "language":
            if let code = event.code, !code.isEmpty {
                detectedLanguage = code
            }
        case "started":
            break
        case "partial":
            if let committed = event.committed {
                liveCommitted = committed
            }
            livePartial = event.text ?? ""
        case "commit":
            if let committed = event.committed {
                liveCommitted = committed
            }
            livePartial = ""
        case "done":
            let text = (event.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            liveCommitted = text
            livePartial = ""
            finishWithTranscript(text)
        case "cancelled":
            state = .idle
        case "limit":
            stopDictation()
        case "error":
            let msg = event.message ?? "Unknown error"
            if state.isRecording || state == .finishing {
                recorder.stop()
                HotKeyManager.shared.unregisterEscape()
            }
            state = .error(msg)
            overlay?.show()
            scheduleHide(after: 3.0)
        default:
            break
        }
    }

    private func finishWithTranscript(_ text: String) {
        guard !text.isEmpty else {
            state = .done("No speech detected")
            scheduleHide(after: 1.2)
            return
        }

        let langTag = detectedLanguage ?? (Self.containsPersianOrArabic(text) ? "fa" : "en")
        copyToClipboard(text)
        history.insert(TranscriptItem(text: text, model: langTag), at: 0)
        if history.count > 12 {
            history = Array(history.prefix(12))
        }
        Self.saveHistory(history)

        refreshAccessibilityStatus()
        if autoPaste && hasAccessibilityPermission {
            simulatePaste()
            state = .done("Pasted")
        } else {
            state = .done("Copied")
        }

        scheduleHide(after: 1.3)
    }

    private func simulatePaste() {
        let src = CGEventSource(stateID: .hidSystemState)
        let keyVDown = CGEvent(keyboardEventSource: src, virtualKey: 0x09, keyDown: true)
        let keyVUp = CGEvent(keyboardEventSource: src, virtualKey: 0x09, keyDown: false)
        keyVDown?.flags = .maskCommand
        keyVUp?.flags = .maskCommand
        keyVDown?.post(tap: .cghidEventTap)
        keyVUp?.post(tap: .cghidEventTap)
    }

    private func scheduleHide(after seconds: TimeInterval) {
        hideWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.overlay?.hide(animated: true)
            if case .done = self.state {
                self.state = .idle
            }
        }
        hideWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: item)
    }

    private func checkMicrophonePermission(completion: @escaping (Bool) -> Void) {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            completion(true)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { granted in
                DispatchQueue.main.async {
                    completion(granted)
                }
            }
        case .denied, .restricted:
            completion(false)
        @unknown default:
            completion(false)
        }
    }

    private static let historyKey = "tasr.history"

    private static func loadHistory() -> [TranscriptItem] {
        guard let data = UserDefaults.standard.data(forKey: historyKey),
              let items = try? JSONDecoder().decode([TranscriptItem].self, from: data) else {
            return []
        }
        return items
    }

    private static func saveHistory(_ items: [TranscriptItem]) {
        if let data = try? JSONEncoder().encode(items) {
            UserDefaults.standard.set(data, forKey: historyKey)
        }
    }
}
