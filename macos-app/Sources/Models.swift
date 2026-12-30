import Carbon
import Foundation

struct LanguagePack: Identifiable, Decodable, Equatable {
    let id: String
    let format: String
    let size_mb: Double
    var downloaded: Bool
    var active: Bool

    var displayName: String {
        let names = id.split(separator: "-").map { code -> String in
            let key = String(code).lowercased()
            if let mapped = Self.codeNames[key] {
                return mapped
            }
            return Locale(identifier: "en").localizedString(forLanguageCode: key)?.capitalized ?? key.uppercased()
        }
        return names.joined(separator: " · ")
    }

    var sizeText: String {
        size_mb > 0 ? String(format: "%.0f MB", size_mb) : ""
    }

    func matches(query: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty { return true }
        if displayName.lowercased().contains(q) || id.lowercased().contains(q) {
            return true
        }
        let tokens = id.split(separator: "-").map(String.init)
        for token in tokens {
            if let aliases = Self.searchAliases[token], aliases.contains(where: { $0.contains(q) || q.contains($0) }) {
                return true
            }
        }
        return false
    }

    private static let searchAliases: [String: [String]] = [
        "fa": ["farsi", "persian", "iran", "فارسی"],
        "en": ["english", "eng", "انگلیسی"],
        "ar": ["arabic", "arab", "عربی"],
        "de": ["german", "deutsch", "germany"],
        "fr": ["french", "francais", "france"],
        "es": ["spanish", "espanol", "spain"],
        "it": ["italian", "italiano", "italy"],
        "pt": ["portuguese", "portugal", "brazil"],
        "ru": ["russian", "russia"],
        "uk": ["ukrainian", "ukraine"],
        "tr": ["turkish", "turk", "turkey", "turkiye"],
        "zh": ["chinese", "mandarin", "china"],
        "yue": ["cantonese", "hongkong"],
        "ja": ["japanese", "japan", "nihongo"],
        "ko": ["korean", "korea", "hangul"],
        "nl": ["dutch", "netherlands"],
        "he": ["hebrew", "ivrit"],
        "ku": ["kurdish", "kurmanji", "sorani", "کوردی"],
        "hi": ["hindi", "india"],
        "ur": ["urdu", "pakistan"],
        "az": ["azeri", "azerbaijani"],
    ]

    private static let codeNames: [String: String] = [
        "en": "English",
        "fa": "Persian",
        "ar": "Arabic",
        "tr": "Turkish",
        "az": "Azerbaijani",
        "fr": "French",
        "de": "German",
        "es": "Spanish",
        "it": "Italian",
        "pt": "Portuguese",
        "ru": "Russian",
        "uk": "Ukrainian",
        "zh": "Chinese",
        "yue": "Cantonese",
        "ja": "Japanese",
        "ko": "Korean",
        "hi": "Hindi",
        "ur": "Urdu",
        "bn": "Bengali",
        "he": "Hebrew",
        "ku": "Kurdish",
        "nl": "Dutch",
        "sv": "Swedish",
        "no": "Norwegian",
        "da": "Danish",
        "pl": "Polish",
        "cs": "Czech",
        "sk": "Slovak",
        "el": "Greek",
        "ro": "Romanian",
        "sq": "Albanian",
        "vi": "Vietnamese",
        "th": "Thai",
        "id": "Indonesian",
        "ms": "Malay",
        "am": "Amharic",
        "be": "Belarusian",
        "ka": "Georgian",
        "hy": "Armenian",
        "kk": "Kazakh",
        "ky": "Kyrgyz",
        "uz": "Uzbek",
        "tg": "Tajik",
        "tk": "Turkmen",
        "mn": "Mongolian",
        "my": "Burmese",
        "km": "Khmer",
        "lo": "Lao",
        "fi": "Finnish",
        "et": "Estonian",
        "hu": "Hungarian",
        "lt": "Lithuanian",
        "lv": "Latvian",
        "is": "Icelandic",
        "af": "Afrikaans",
    ]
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

enum TranslateShortcutOption: String, CaseIterable, Identifiable {
    case optionT = "option_t"
    case optionR = "option_r"
    case optionG = "option_g"
    case optionReturn = "option_return"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .optionT: return "⌥ T"
        case .optionR: return "⌥ R"
        case .optionG: return "⌥ G"
        case .optionReturn: return "⌥ ↩"
        }
    }

    var keyCode: UInt32 {
        switch self {
        case .optionT: return UInt32(kVK_ANSI_T)
        case .optionR: return UInt32(kVK_ANSI_R)
        case .optionG: return UInt32(kVK_ANSI_G)
        case .optionReturn: return UInt32(kVK_Return)
        }
    }

    var modifiers: UInt32 {
        UInt32(optionKey)
    }
}

enum TargetLanguageOption: String, CaseIterable, Identifiable {
    case en, fa, de, fr, es, ar, tr, ru, it, pt, nl, zh, ja, ko

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .en: return "English"
        case .fa: return "Persian"
        case .de: return "German"
        case .fr: return "French"
        case .es: return "Spanish"
        case .ar: return "Arabic"
        case .tr: return "Turkish"
        case .ru: return "Russian"
        case .it: return "Italian"
        case .pt: return "Portuguese"
        case .nl: return "Dutch"
        case .zh: return "Chinese"
        case .ja: return "Japanese"
        case .ko: return "Korean"
        }
    }

    var shortCode: String { rawValue.uppercased() }

    var isRTL: Bool {
        self == .fa || self == .ar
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
    let active: String?
    let models: [LanguagePack]?
    let downloaded: Bool?
    let translated: String?
    let target: String?
    let source: String?
    let seq: Int?
}
