import Carbon
import Foundation

enum ASRModelOption: String, CaseIterable, Identifiable {
    case fa = "fa"
    case enFa = "en-fa"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .fa: return "فارسی (fa)"
        case .enFa: return "فارسی + انگلیسی (en-fa)"
        }
    }

    var badge: String {
        switch self {
        case .fa: return "FA"
        case .enFa: return "EN+FA"
        }
    }

    var defaultLanguage: String {
        switch self {
        case .fa: return "fa"
        case .enFa: return "auto"
        }
    }
}

enum ShortcutOption: String, CaseIterable, Identifiable {
    case optionSpace = "option_space"
    case controlSpace = "control_space"
    case commandShiftSpace = "command_shift_space"
    case optionD = "option_d"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .optionSpace: return "⌥ Space"
        case .controlSpace: return "⌃ Space"
        case .commandShiftSpace: return "⌘⇧ Space"
        case .optionD: return "⌥ D"
        }
    }

    var keyCode: UInt32 {
        switch self {
        case .optionSpace, .controlSpace, .commandShiftSpace:
            return UInt32(kVK_Space)
        case .optionD:
            return UInt32(kVK_ANSI_D)
        }
    }

    var modifiers: UInt32 {
        switch self {
        case .optionSpace:
            return UInt32(optionKey)
        case .controlSpace:
            return UInt32(controlKey)
        case .commandShiftSpace:
            return UInt32(cmdKey | shiftKey)
        case .optionD:
            return UInt32(optionKey)
        }
    }
}

enum DictationState: Equatable {
    case initializing
    case loading(String)
    case idle
    case recording
    case finishing
    case done(String)
    case error(String)

    var isRecording: Bool {
        if case .recording = self { return true }
        return false
    }

    var isBusy: Bool {
        switch self {
        case .recording, .finishing: return true
        default: return false
        }
    }
}

struct TranscriptItem: Identifiable, Codable, Equatable {
    let id: UUID
    let text: String
    let model: String
    let timestamp: Date

    init(id: UUID = UUID(), text: String, model: String, timestamp: Date = Date()) {
        self.id = id
        self.text = text
        self.model = model
        self.timestamp = timestamp
    }
}

struct HelperEvent: Decodable {
    let type: String
    let state: String?
    let model: String?
    let language: String?
    let code: String?
    let text: String?
    let open: String?
    let tail: String?
    let committed: String?
    let stage: String?
    let message: String?
}
