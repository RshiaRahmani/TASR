import AppKit
import SwiftUI

struct MenuBarView: View {
    @ObservedObject var state: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Minimal header
            HStack(spacing: 8) {
                Circle()
                    .fill(statusColor)
                    .frame(width: 8, height: 8)
                Text("TASR")
                    .font(.system(size: 13, weight: .bold))
                Text("EN · FA")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.secondary.opacity(0.14))
                    .clipShape(Capsule())
                Spacer()
                Text(statusText)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            // Primary toggle button
            Button {
                state.toggleDictation()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: state.state.isRecording ? "stop.fill" : "mic.fill")
                        .font(.system(size: 12))
                    Text(state.state.isRecording ? "Stop & Insert" : "Start Dictation")
                        .font(.system(size: 12.5, weight: .semibold))
                    Spacer()
                    Text(state.selectedShortcut.label)
                        .font(.system(size: 10.5, weight: .medium, design: .rounded))
                        .opacity(0.8)
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(state.state.isRecording ? .red : .accentColor)

            // Compact settings
            VStack(spacing: 8) {
                HStack {
                    Text("Shortcut")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Picker("", selection: $state.selectedShortcut) {
                        ForEach(ShortcutOption.allCases) { option in
                            Text(option.label).tag(option)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 130)
                }

                Toggle(isOn: $state.autoPaste) {
                    Text("Auto-paste into active app")
                        .font(.system(size: 11.5))
                }
                .toggleStyle(.switch)
                .controlSize(.small)

                if state.autoPaste && !state.hasAccessibilityPermission {
                    HStack(spacing: 6) {
                        Image(systemName: "hand.raised.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(.orange)
                        Text("Needs Accessibility")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Enable") {
                            state.requestAccessibilityPermission()
                        }
                        .font(.system(size: 10.5))
                        .controlSize(.mini)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color.orange.opacity(0.1))
                    .clipShape(RoundedRectangle(cornerRadius: 7))
                }
            }

            // Recent transcripts (only shown when non-empty)
            if !state.history.isEmpty {
                Divider()

                HStack {
                    Text("Recent")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Clear") {
                        state.clearHistory()
                    }
                    .font(.system(size: 10.5))
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                }

                VStack(spacing: 4) {
                    ForEach(state.history.prefix(4)) { item in
                        let isRTL = AppState.containsPersianOrArabic(item.text)
                        Button {
                            state.copyToClipboard(item.text)
                        } label: {
                            HStack(spacing: 6) {
                                Text(item.model.uppercased())
                                    .font(.system(size: 9, weight: .bold, design: .rounded))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 22)
                                Text(item.text)
                                    .font(.system(size: 12))
                                    .lineLimit(1)
                                    .frame(maxWidth: .infinity, alignment: isRTL ? .trailing : .leading)
                                    .environment(\.layoutDirection, isRTL ? .rightToLeft : .leftToRight)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .background(Color.secondary.opacity(0.08))
                            .clipShape(RoundedRectangle(cornerRadius: 7))
                        }
                        .buttonStyle(.plain)
                        .help("Click to copy")
                    }
                }
            }

            Divider()

            HStack {
                Text("Offline · Auto language")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                Spacer()
                Button("Quit") {
                    state.shutdown()
                    NSApplication.shared.terminate(nil)
                }
                .font(.system(size: 11))
                .keyboardShortcut("q", modifiers: .command)
            }
        }
        .padding(14)
        .frame(width: 276)
        .onAppear {
            state.refreshAccessibilityStatus()
        }
    }

    private var statusColor: Color {
        switch state.state {
        case .idle, .done: return .green
        case .recording: return .red
        case .finishing, .loading, .initializing: return .orange
        case .error: return .yellow
        }
    }

    private var statusText: String {
        switch state.state {
        case .initializing: return "Starting…"
        case .loading: return "Loading…"
        case .idle: return "Ready"
        case .recording: return "Listening…"
        case .finishing: return "Finishing…"
        case .done(let msg): return msg
        case .error: return "Error"
        }
    }
}
