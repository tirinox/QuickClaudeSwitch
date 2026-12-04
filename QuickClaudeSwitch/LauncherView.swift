import AppKit
import SwiftUI

struct LauncherView: View {
    let store: SessionStore
    @State private var query = ""
    @FocusState private var searchFocused: Bool

    private var visible: [Session] {
        let live = store.sessions.filter { !$0.isArchived }
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return live }
        return live.filter { $0.searchText.localizedCaseInsensitiveContains(q) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            TextField("Сессия, проект, ветка…", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 17))
                .focused($searchFocused)
                .padding(16)
            Divider()
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(visible) { session in
                        Button { NSWorkspace.shared.open(session.url) } label: {
                            SessionRow(session: session)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(8)
            }
        }
        .frame(width: 960, height: 600)
        .onAppear { searchFocused = true }
    }
}

private struct SessionRow: View {
    let session: Session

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
            Text("\(ageLabel(session.lastActivityAt)) · \(session.turns) запр.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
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
