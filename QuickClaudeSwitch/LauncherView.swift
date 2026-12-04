import SwiftUI

struct LauncherView: View {
    @Bindable var model: LauncherModel
    @FocusState private var searchFocused: Bool

    var body: some View {
        let sessions = model.visible
        VStack(alignment: .leading, spacing: 0) {
            TextField("Сессия, проект, ветка…", text: $model.query)
                .textFieldStyle(.plain)
                .font(.system(size: 17))
                .focused($searchFocused)
                .padding(16)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(Array(sessions.enumerated()), id: \.element.id) { index, session in
                            Button { model.onOpen(session) } label: {
                                SessionRow(
                                    session: session,
                                    hint: index < 9 ? "⌘\(index + 1)" : nil,
                                    isSelected: session.id == model.selectedID
                                )
                            }
                            .buttonStyle(.plain)
                            .id(session.id)
                        }
                    }
                    .padding(8)
                }
                .onChange(of: model.selectedID) { _, id in
                    if let id { proxy.scrollTo(id) }
                }
            }
            Divider()
            HStack(spacing: 14) {
                Text("↑↓ выбрать")
                Text("↵ открыть")
                Text("⌘1–9 открыть №")
                Text("Esc закрыть")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 16)
            .padding(.vertical, 7)
        }
        .frame(width: 960, height: 600)
        .onAppear { searchFocused = true }
        .onChange(of: model.showCount) { searchFocused = true }
    }
}

private struct SessionRow: View {
    let session: Session
    let hint: String?
    let isSelected: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Circle()
                .fill(session.status.color)
                .frame(width: 9, height: 9)
                .padding(.top, 5)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(session.title).fontWeight(.medium).lineLimit(1)
                    Text(URL(filePath: session.cwd).lastPathComponent)
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                if let subtitle = session.subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.callout)
                        .foregroundStyle(session.status == .waiting ? .orange : .secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 3) {
                Text("\(ageLabel(session.lastActivityAt)) · \(session.turns) запр.")
                if let hint {
                    Text(hint).monospacedDigit()
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(isSelected ? Color.accentColor.opacity(0.22) : .clear, in: .rect(cornerRadius: 8))
        .contentShape(Rectangle())
    }
}

extension Session.Status {
    var color: Color {
        switch self {
        case .waiting: .orange
        case .failed: .red
        case .working: .blue
        case .unread: .green
        case .sleeping: .gray
        }
    }
}

/// "сейчас", "12 мин", "3 ч", "2 д", "5 нед".
func ageLabel(_ date: Date, now: Date = .now) -> String {
    let minutes = Int(now.timeIntervalSince(date) / 60)
    switch minutes {
    case ..<1: return "сейчас"
    case ..<60: return "\(minutes) мин"
    case ..<1440: return "\(minutes / 60) ч"
    case ..<10080: return "\(minutes / 1440) д"
    default: return "\(minutes / 10080) нед"
    }
}
