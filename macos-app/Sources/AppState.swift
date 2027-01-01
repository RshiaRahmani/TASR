import AVFoundation
import ApplicationServices
import AppKit
import Combine
import Foundation

@MainActor
final class AppState: ObservableObject {
    @Published var state: DictationState = .initializing
    @Published var selectedModelId: String {
        didSet {
            UserDefaults.standard.set(selectedModelId, forKey: "tasr.model")
        }
    }
    @Published var selectedShortcut: ShortcutOption {
        didSet {
            UserDefaults.standard.set(selectedShortcut.rawValue, forKey: "tasr.shortcut")
            HotKeyManager.shared.register(shortcut: selectedShortcut)
        }
    }
    @Published var selectedTranslateShortcut: TranslateShortcutOption {
        didSet {
            UserDefaults.standard.set(selectedTranslateShortcut.rawValue, forKey: "tasr.translateShortcut")
            HotKeyManager.shared.registerTranslate(shortcut: selectedTranslateShortcut)
        }
    }
    @Published var translateTarget: TargetLanguageOption {
        didSet {
            UserDefaults.standard.set(translateTarget.rawValue, forKey: "tasr.translateTarget")
        }
    }
    @Published var autoPaste: Bool {
        didSet {
            UserDefaults.standard.set(autoPaste, forKey: "tasr.autoPaste")
        }
    }

    @Published var availableModels: [LanguagePack] = []
    @Published var downloadingModels: Set<String> = []
    @Published var downloadError: String? = nil

    @Published var detectedLanguage: String? = nil
    @Published var isTranslatingMode: Bool = false
    @Published var liveCommitted: String = ""
    @Published var livePartial: String = ""
    @Published var liveTranslation: String = ""
    @Published var audioLevel: Float = 0
    @Published var history: [TranscriptItem] = []
    @Published var hasAccessibilityPermission: Bool = false

    let updater = UpdateChecker()
    private let client = TinyASRClient()
    private let recorder = AudioRecorder()
    private var overlay: OverlayWindowController?
    private var hideWorkItem: DispatchWorkItem?
    private var didStart = false
    private var hasShownLaunchToast = false

    init() {
        let savedModel = UserDefaults.standard.string(forKey: "tasr.model") ?? "en-fa"
        let savedShortcut = UserDefaults.standard.string(forKey: "tasr.shortcut")
            .flatMap(ShortcutOption.init(rawValue:)) ?? .optionSpace
        let savedTranslateShortcut = UserDefaults.standard.string(forKey: "tasr.translateShortcut")
            .flatMap(TranslateShortcutOption.init(rawValue:)) ?? .optionT
        let savedTarget = UserDefaults.standard.string(forKey: "tasr.translateTarget")
            .flatMap(TargetLanguageOption.init(rawValue:)) ?? .en
        let savedAutoPaste = UserDefaults.standard.object(forKey: "tasr.autoPaste") as? Bool ?? true

        self.selectedModelId = savedModel
        self.selectedShortcut = savedShortcut
        self.selectedTranslateShortcut = savedTranslateShortcut
        self.translateTarget = savedTarget
        self.autoPaste = savedAutoPaste
        self.history = Self.loadHistory()
        self.hasAccessibilityPermission = AXIsProcessTrusted()
        self.overlay = OverlayWindowController(appState: self)

        configureCallbacks()
    }

    var downloadedCount: Int {
        availableModels.filter(\.downloaded).count
    }

    var activeModelDisplayName: String {
        let count = downloadedCount
        if count > 1 {
            return "Auto (\(count))"
        }
        if let pack = availableModels.first(where: { $0.id == selectedModelId }) {
            return pack.displayName
        }
        return "Auto"
    }

    var activeModelShortBadge: String {
        if let code = detectedLanguage?.lowercased(), !code.isEmpty {
            return code.uppercased()
        }
        let count = downloadedCount
        if count > 1 {
            return "AUTO · \(count)"
        }
        return "AUTO"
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
            return Self.containsRTLScript(sample)
        }
        if let code = detectedLanguage?.lowercased() {
            return ["fa", "ar", "ur", "he", "ku"].contains(code)
        }
        return ["fa", "ar", "he", "ku"].contains(selectedModelId)
    }

    static func containsRTLScript(_ text: String) -> Bool {
        for scalar in text.unicodeScalars {
            if (0x0590...0x05FF).contains(scalar.value)
                || (0x0600...0x06FF).contains(scalar.value)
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
        HotKeyManager.shared.onTranslateHotKey = { [weak self] in
            self?.toggleTranslateDictation()
        }
        HotKeyManager.shared.onEscapeHotKey = { [weak self] in
            self?.cancelDictation()
        }
        HotKeyManager.shared.register(shortcut: selectedShortcut)
        HotKeyManager.shared.registerTranslate(shortcut: selectedTranslateShortcut)

        startBackend()
        updater.startAutomaticChecks()
    }

    func shutdown() {
        updater.stop()
        recorder.stop()
        HotKeyManager.shared.unregisterEscape()
        HotKeyManager.shared.unregisterMain()
        HotKeyManager.shared.unregisterTranslate()
        client.stop()
    }

    func refreshModels() {
        client.listModels()
    }

    func downloadModel(_ modelId: String) {
        downloadError = nil
        downloadingModels.insert(modelId)
        client.downloadModel(modelId)
    }

    func selectModel(_ modelId: String) {
        guard modelId != selectedModelId else { return }
        if state.isRecording {
            cancelDictation()
        }
        selectedModelId = modelId
        detectedLanguage = nil
        state = .loading(modelId)
        client.loadModel(modelId)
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
            startDictation(translateTo: nil)
        case .loading, .initializing:
            overlay?.show()
            scheduleHide(after: 1.8)
        case .finishing:
            break
        }
    }

    func toggleTranslateDictation() {
        switch state {
        case .recording:
            stopDictation()
        case .idle, .done, .error:
            startDictation(translateTo: translateTarget.rawValue)
        case .loading, .initializing:
            overlay?.show()
            scheduleHide(after: 1.8)
        case .finishing:
            break
        }
    }

    func startDictation(translateTo: String? = nil) {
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
            self.isTranslatingMode = translateTo != nil
            self.liveCommitted = ""
            self.livePartial = ""
            self.liveTranslation = ""
            self.audioLevel = 0
            self.client.startStream(language: "auto", translateTo: translateTo)

            do {
                try self.recorder.start()
                self.state = .recording
                HotKeyManager.shared.registerEscape()
                self.overlay?.show()
            } catch {
                self.client.cancelStream()
                self.isTranslatingMode = false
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
        liveTranslation = ""
        isTranslatingMode = false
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
        state = .loading(selectedModelId)
        do {
            try client.start(initialModel: selectedModelId, threads: 2)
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
                state = .loading(event.model ?? selectedModelId)
            }
        case "ready":
            if let model = event.model, !model.isEmpty {
                selectedModelId = model
            }
            state = .idle
            client.listModels()
            if !hasShownLaunchToast {
                hasShownLaunchToast = true
                state = .done("Ready · \(selectedShortcut.label)")
                overlay?.show()
                scheduleHide(after: 1.8)
            }
        case "models":
            if let models = event.models {
                // Sort: active first, then downloaded, then alphabetical
                availableModels = models.sorted { a, b in
                    if a.active != b.active { return a.active }
                    if a.downloaded != b.downloaded { return a.downloaded }
                    return a.displayName < b.displayName
                }
            }
        case "download_started":
            if let model = event.model {
                downloadingModels.insert(model)
            }
        case "download_done":
            if let model = event.model {
                downloadingModels.remove(model)
                if let idx = availableModels.firstIndex(where: { $0.id == model }) {
                    availableModels[idx].downloaded = true
                }
            }
            downloadError = nil
            client.listModels()
        case "download_error":
            if let model = event.model {
                downloadingModels.remove(model)
            }
            downloadError = event.message ?? "Download failed"
        case "model_switched":
            if let model = event.model, !model.isEmpty {
                selectedModelId = model
                liveCommitted = ""
                livePartial = ""
                liveTranslation = ""
                client.listModels()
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
        case "translation":
            if isTranslatingMode, let text = event.text {
                liveTranslation = text
            }
        case "translation_error":
            if let msg = event.message {
                NSLog("TASR translation error: \(msg)")
            }
        case "done":
            let sourceText = (event.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let translatedText = (event.translated ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let wasTranslating = isTranslatingMode
            let targetCode = event.target ?? translateTarget.rawValue
            liveCommitted = sourceText
            livePartial = ""
            if wasTranslating && !translatedText.isEmpty {
                liveTranslation = translatedText
                finishWithTranscript(translatedText, tagOverride: "→\(targetCode.uppercased())")
            } else {
                finishWithTranscript(sourceText, tagOverride: nil)
            }
            isTranslatingMode = false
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

    private func finishWithTranscript(_ text: String, tagOverride: String? = nil) {
        guard !text.isEmpty else {
            state = .done("No speech detected")
            scheduleHide(after: 1.2)
            return
        }

        let langTag = tagOverride ?? detectedLanguage ?? (Self.containsRTLScript(text) ? "fa" : selectedModelId)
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
