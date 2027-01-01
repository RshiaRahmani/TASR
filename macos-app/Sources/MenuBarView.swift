import AppKit
import SwiftUI

struct MenuBarView: View {
    @ObservedObject var state: AppState
    @ObservedObject private var updater: UpdateChecker
    @State private var showLanguages = false
    @State private var searchQuery = ""
    @State private var copiedItemID: UUID? = nil

    init(state: AppState) {
        self.state = state
        self._updater = ObservedObject(wrappedValue: state.updater)
    }

    private var filteredModels: [LanguagePack] {
        state.availableModels.filter { $0.matches(query: searchQuery) }
    }

    private let brandGradient = LinearGradient(
        colors: [
            Color(red: 0.0, green: 0.78, blue: 0.94),
            Color(red: 0.0, green: 0.44, blue: 0.96),
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            headerSection

            // Primary action pill
            Button {
                state.toggleDictation()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: state.state.isRecording ? "stop.fill" : "mic.fill")
                        .font(.system(size: 11.5, weight: .semibold))
                    Text(state.state.isRecording ? "Stop & Insert" : "Start Dictation")
                        .font(.system(size: 12.5, weight: .semibold))
                    Spacer()
                    Text(state.selectedShortcut.label)
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2.5)
                        .background(.white.opacity(0.2))
                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .frame(maxWidth: .infinity)
                .background(
                    Group {
                        if state.state.isRecording {
                            LinearGradient(
                                colors: [Color(red: 0.98, green: 0.32, blue: 0.34), Color(red: 0.86, green: 0.14, blue: 0.24)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        } else {
                            brandGradient
                        }
                    }
                )
                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(.white.opacity(0.22), lineWidth: 0.75)
                )
                .shadow(
                    color: (state.state.isRecording ? Color.red : Color(red: 0.0, green: 0.56, blue: 0.96)).opacity(0.28),
                    radius: 8,
                    y: 3
                )
            }
            .buttonStyle(.plain)

            // Unified settings card
            settingsCard

            // Recent transcripts (clean borderless rows)
            if !state.history.isEmpty && !showLanguages {
                recentSection
            }

            // Subtle update banner when a newer GitHub release is available
            if let release = updater.availableRelease {
                Button {
                    updater.openRelease(release)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.down.circle.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(Color(red: 0.0, green: 0.68, blue: 0.94))
                        Text("Update \(release.tag_name) available")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.primary)
                        Spacer()
                        Text("Download")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(Color(red: 0.0, green: 0.62, blue: 0.94))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(Color(red: 0.0, green: 0.65, blue: 0.95).opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(Color(red: 0.0, green: 0.65, blue: 0.95).opacity(0.28), lineWidth: 0.75)
                    )
                }
                .buttonStyle(.plain)
            }

            // Minimal footer
            footerSection
        }
        .padding(14)
        .frame(width: 316)
        .onAppear {
            state.refreshAccessibilityStatus()
        }
    }

    private var headerSection: some View {
        HStack(spacing: 10) {
            ZStack {
                ScallopedBadgeShape(lobes: 8, depth: 0.10)
                    .fill(brandGradient)
                    .frame(width: 34, height: 34)
                    .shadow(color: Color(red: 0.0, green: 0.65, blue: 0.95).opacity(0.42), radius: 7, y: 1)

                CuteBlobFaceView(
                    level: state.state.isRecording ? CGFloat(state.audioLevel) : 0,
                    isRecording: state.state.isRecording
                )
                .scaleEffect(0.58)
            }

            VStack(alignment: .leading, spacing: 1) {
                Text("Mimiky")
                    .font(.system(size: 14.5, weight: .bold, design: .rounded))
                    .foregroundStyle(.primary)
                if let activeSubtitle = activeStatusSubtitle {
                    Text(activeSubtitle)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer()

            Text(state.activeModelShortBadge)
                .font(.system(size: 9.5, weight: .bold, design: .rounded))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(.primary.opacity(0.06))
                .clipShape(Capsule())
        }
    }

    private var settingsCard: some View {
        VStack(spacing: 0) {
            // Shortcut row
            HStack(spacing: 9) {
                rowIcon("command", color: .blue)
                Text("Shortcut")
                    .font(.system(size: 12, weight: .medium))
                Spacer()
                Menu {
                    ForEach(ShortcutOption.allCases) { option in
                        Button {
                            state.selectedShortcut = option
                        } label: {
                            HStack {
                                Text(option.label)
                                if option == state.selectedShortcut {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(state.selectedShortcut.label)
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .foregroundStyle(.primary.opacity(0.85))
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(.primary.opacity(0.06))
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 9)

            cardDivider

            // Live Translate row (target language + Alt shortcut)
            HStack(spacing: 9) {
                rowIcon("character.bubble", color: .purple)
                Text("Translate")
                    .font(.system(size: 12, weight: .medium))
                Spacer()
                Menu {
                    ForEach(TargetLanguageOption.allCases) { target in
                        Button {
                            state.translateTarget = target
                        } label: {
                            HStack {
                                Text(target.displayName)
                                if target == state.translateTarget {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 3) {
                        Text(state.translateTarget.shortCode)
                            .font(.system(size: 10.5, weight: .bold, design: .rounded))
                            .foregroundStyle(.primary.opacity(0.85))
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 8, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(.primary.opacity(0.06))
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()

                Menu {
                    ForEach(TranslateShortcutOption.allCases) { option in
                        Button {
                            state.selectedTranslateShortcut = option
                        } label: {
                            HStack {
                                Text(option.label)
                                if option == state.selectedTranslateShortcut {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 3) {
                        Text(state.selectedTranslateShortcut.label)
                            .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                            .foregroundStyle(.primary.opacity(0.85))
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 8, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(.primary.opacity(0.06))
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 9)

            cardDivider

            // Languages row
            Button {
                withAnimation(.spring(response: 0.24, dampingFraction: 0.85)) {
                    showLanguages.toggle()
                }
                if showLanguages && state.availableModels.isEmpty {
                    state.refreshModels()
                }
                if !showLanguages {
                    searchQuery = ""
                } else {
                    state.refreshModels()
                }
            } label: {
                HStack(spacing: 9) {
                    rowIcon("globe", color: .cyan)
                    Text("Languages")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.primary)
                    Spacer()
                    Text(state.activeModelDisplayName)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Image(systemName: showLanguages ? "chevron.up" : "chevron.right")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 9)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if showLanguages {
                cardDivider
                languagesDrawer
            }

            cardDivider

            // Auto-paste row (properly left-right aligned!)
            HStack(spacing: 9) {
                rowIcon("doc.on.clipboard", color: .indigo)
                Text("Auto-paste")
                    .font(.system(size: 12, weight: .medium))
                Spacer()
                Toggle("", isOn: $state.autoPaste)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.mini)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 9)

            if state.autoPaste && !state.hasAccessibilityPermission {
                cardDivider
                HStack(spacing: 8) {
                    Image(systemName: "hand.raised.fill")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.orange)
                    Text("Accessibility required")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Button("Enable") {
                        state.requestAccessibilityPermission()
                    }
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3)
                    .background(Color.orange.opacity(0.14))
                    .clipShape(Capsule())
                    .buttonStyle(.plain)
                    .fixedSize()
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 8)
                .background(Color.orange.opacity(0.06))
            }
        }
        .background(.primary.opacity(0.045))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(.primary.opacity(0.08), lineWidth: 0.75)
        )
    }

    private var languagesDrawer: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
                TextField("Search languages…", text: $searchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11.5))
                if !searchQuery.isEmpty {
                    Button {
                        searchQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(.primary.opacity(0.05))
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))

            if let err = state.downloadError {
                Text(err)
                    .font(.system(size: 10))
                    .foregroundStyle(.red)
                    .lineLimit(2)
            }

            if state.availableModels.isEmpty {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Loading language packs…")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
            } else if filteredModels.isEmpty {
                VStack(spacing: 6) {
                    Text("No matches for \"\(searchQuery)\"")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Button("Clear search") {
                        searchQuery = ""
                    }
                    .font(.system(size: 10.5, weight: .medium))
                    .buttonStyle(.plain)
                    .foregroundStyle(Color(red: 0.0, green: 0.65, blue: 0.95))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
            } else {
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(spacing: 2) {
                        ForEach(filteredModels) { pack in
                            languageRow(pack)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: min(CGFloat(filteredModels.count) * 38, 190))
            }
        }
        .padding(9)
    }

    private func languageRow(_ pack: LanguagePack) -> some View {
        let isDownloading = state.downloadingModels.contains(pack.id)

        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(pack.displayName)
                    .font(.system(size: 11.5, weight: pack.active ? .semibold : .regular))
                    .lineLimit(1)
                Text("\(pack.id) · \(pack.sizeText)")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.tertiary)
            }
            Spacer()

            if isDownloading {
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 48)
            } else if pack.downloaded {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(Color(red: 0.0, green: 0.68, blue: 0.92))
                    .help(pack.active ? "Active (auto-detected)" : "Included in auto-detection")
            } else {
                Button {
                    state.downloadModel(pack.id)
                } label: {
                    Image(systemName: "icloud.and.arrow.down")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 22)
                        .background(.primary.opacity(0.06))
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .help("Download \(pack.displayName) (\(pack.sizeText))")
            }
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 5)
        .background(pack.active ? Color(red: 0.0, green: 0.65, blue: 0.95).opacity(0.10) : Color.clear)
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
    }

    private var recentSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("RECENT")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .tracking(0.5)
                Spacer()
                Button("Clear") {
                    state.clearHistory()
                }
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.secondary)
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 2)

            VStack(spacing: 2) {
                ForEach(state.history.prefix(4)) { item in
                    RecentTranscriptRow(
                        item: item,
                        isCopied: copiedItemID == item.id,
                        onCopy: {
                            state.copyToClipboard(item.text)
                            copiedItemID = item.id
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                                if copiedItemID == item.id {
                                    copiedItemID = nil
                                }
                            }
                        }
                    )
                }
            }
        }
    }

    private var footerSection: some View {
        HStack(spacing: 8) {
            Button {
                if let release = updater.availableRelease {
                    updater.openRelease(release)
                } else {
                    updater.checkForUpdates(manual: true)
                }
            } label: {
                HStack(spacing: 4) {
                    if case .checking = updater.status {
                        ProgressView()
                            .controlSize(.mini)
                    } else {
                        Image(systemName: updaterIconName)
                            .font(.system(size: 10))
                    }
                    Text(updaterLabel)
                        .font(.system(size: 10.5, weight: .medium))
                }
                .foregroundStyle(updaterColor)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Check GitHub Releases for updates (automatic every 6h)")

            Spacer()

            Button {
                state.shutdown()
                NSApplication.shared.terminate(nil)
            } label: {
                HStack(spacing: 4) {
                    Text("Quit")
                        .font(.system(size: 11, weight: .medium))
                    Text("⌘Q")
                        .font(.system(size: 9.5, design: .rounded))
                        .opacity(0.55)
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut("q", modifiers: .command)
        }
        .padding(.top, 2)
    }

    private var updaterIconName: String {
        switch updater.status {
        case .upToDate: return "checkmark.circle"
        case .updateAvailable: return "arrow.down.circle.fill"
        case .error: return "exclamationmark.triangle"
        default: return "arrow.triangle.2.circlepath"
        }
    }

    private var updaterLabel: String {
        switch updater.status {
        case .checking: return "Checking…"
        case .upToDate: return "Up to date"
        case .updateAvailable(let rel): return "Get \(rel.tag_name)"
        case .error: return "Check failed"
        default: return "v\(updater.currentVersion) · Check updates"
        }
    }

    private var updaterColor: Color {
        switch updater.status {
        case .upToDate: return .green
        case .updateAvailable: return Color(red: 0.0, green: 0.65, blue: 0.95)
        case .error: return .orange
        default: return .secondary
        }
    }

    private var cardDivider: some View {
        Divider()
            .opacity(0.45)
            .padding(.leading, 38)
    }

    private func rowIcon(_ systemName: String, color: Color) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(color.opacity(0.16))
                .frame(width: 22, height: 22)
            Image(systemName: systemName)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(color)
        }
    }

    private var activeStatusSubtitle: String? {
        switch state.state {
        case .initializing: return "Starting…"
        case .loading: return "Loading model…"
        case .recording: return "Listening…"
        case .finishing: return "Finishing…"
        case .error: return "Error"
        case .idle, .done: return nil
        }
    }
}

private struct RecentTranscriptRow: View {
    let item: TranscriptItem
    let isCopied: Bool
    let onCopy: () -> Void

    @State private var isHovering = false

    var body: some View {
        let isRTL = AppState.containsRTLScript(item.text)
        Button(action: onCopy) {
            HStack(spacing: 8) {
                Text(isCopied ? "✓" : item.model.uppercased())
                    .font(.system(size: 8.5, weight: .bold, design: .rounded))
                    .foregroundStyle(isCopied ? Color.green : Color.secondary)
                    .frame(width: 24, height: 17)
                    .background((isCopied ? Color.green : Color.primary).opacity(isCopied ? 0.14 : 0.06))
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))

                Text(item.text)
                    .font(.system(size: 12))
                    .foregroundStyle(.primary.opacity(0.9))
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: isRTL ? .trailing : .leading)
                    .environment(\.layoutDirection, isRTL ? .rightToLeft : .leftToRight)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 6)
            .background(isHovering ? Color.primary.opacity(0.06) : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovering = hovering
        }
        .help("Click to copy")
    }
}
