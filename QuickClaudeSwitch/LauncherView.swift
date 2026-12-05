import AppKit
import SwiftUI

struct LauncherView: View {
    @Bindable var model: LauncherModel
    @FocusState private var searchFocused: Bool
    @Environment(\.openSettings) private var openSettings
    @State private var usage = UsageMeter()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            searchBar
            Divider()
            projectChips
            Divider()
            list
            Divider()
            if !usage.limits.isEmpty {
                usageBars
                Divider()
            }
            HStack(spacing: 14) {
                Text("↑↓ выбрать")
                Text("↵ открыть")
                Text("→ в проект")
                Text("← назад")
                Text("⌘1–9 открыть №")
                Text("⌥1–9 проект")
                Text("⌘, настройки")
                Text("Esc закрыть")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 16)
            .padding(.vertical, 7)
        }
        .frame(width: 960, height: 600)
        .onAppear {
            searchFocused = true
            usage.refresh()
            // Settings can only be opened from SwiftUI, so the view lends the model its action.
            model.onOpenSettings = { [openSettings] in
                NSApp.activate()
                openSettings()
            }
        }
        .onChange(of: model.showCount) {
            searchFocused = true
            usage.refresh()
        }
    }

    private var usageBars: some View {
        HStack(spacing: 24) {
            ForEach(usage.limits, id: \.name) { limit in
                HStack(spacing: 8) {
                    Text(limit.name).fontWeight(.medium)
                    ProgressView(value: min(limit.percent, 100), total: 100)
                        .tint(limit.percent >= 90 ? .red : limit.percent >= 70 ? .orange : .green)
                        .frame(width: 120)
                    Text("\(Int(limit.percent.rounded()))%").monospacedDigit()
                    if let reset = limit.resetsAt, reset > .now {
                        Text("сброс через \(ageLabel(.now, now: reset))").foregroundStyle(.secondary)
                    }
                }
            }
            Spacer()
            if let stale = usage.staleSince {
                Text("данные \(ageLabel(stale)) назад").foregroundStyle(.secondary)
            }
        }
        .font(.caption)
        .padding(.horizontal, 16)
        .padding(.vertical, 7)
    }

    private var searchBar: some View {
        HStack(spacing: 10) {
            if let group = model.currentGroup {
                Button("‹ \(model.groupName(group))") { model.back() }
                    .buttonStyle(.bordered)
            }
            TextField("Сессия, проект, ветка…", text: $model.query)
                .textFieldStyle(.plain)
                .font(.system(size: 17))
                .focused($searchFocused)
            Button { model.onOpenSettings() } label: {
                Image(systemName: "gearshape").font(.system(size: 15))
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .help("Настройки (⌘,)")
        }
        .padding(16)
    }

    private var projectChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(Array(model.projects.enumerated()), id: \.offset) { index, project in
                    let waiting = model.info(index).waiting
                    let isCurrent = model.currentGroup == index
                    Button {
                        isCurrent ? model.back() : model.enter(index)
                    } label: {
                        HStack(spacing: 5) {
                            if index < 9 {
                                Text("⌥\(index + 1)").font(.caption).foregroundStyle(.secondary)
                            }
                            Text(project.name)
                            if waiting > 0 {
                                Text("\(waiting)")
                                    .font(.caption.bold())
                                    .padding(.horizontal, 5)
                                    .background(.orange, in: .capsule)
                                    .foregroundStyle(.black)
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(isCurrent ? Color.accentColor.opacity(0.3) : Color.secondary.opacity(0.12),
                                    in: .rect(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
    }

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(model.numberedRows, id: \.row.id) { item in
                        rowView(item.row, number: item.number)
                            .id(item.row.id)
                    }
                }
                .padding(8)
            }
            .onChange(of: model.selectedID) { _, id in
                if let id { proxy.scrollTo(id) }
            }
        }
    }

    @ViewBuilder
    private func rowView(_ row: LauncherModel.Row, number: Int?) -> some View {
        let isSelected = row.id == model.selectedID
        switch row {
        case .section(let title, let count):
            Text("\(title.uppercased())  \(count)")
                .font(.caption.weight(.semibold))
                .foregroundStyle(title == "Ждут тебя" ? .orange : .secondary)
                .padding(.horizontal, 10)
                .padding(.top, 10)
                .padding(.bottom, 2)
        case .group(let group):
            Button { model.enter(group) } label: {
                GroupRow(info: model.info(group), isSelected: isSelected)
            }
            .buttonStyle(.plain)
        case .newSession(let target):
            Button { model.activate(row) } label: {
                NewSessionRow(target: target, isSelected: isSelected)
            }
            .buttonStyle(.plain)
        case .session(let session):
            Button { model.onOpen(session) } label: {
                SessionRow(session: session, hint: number.map { "⌘\($0)" }, isSelected: isSelected)
            }
            .buttonStyle(.plain)
        }
    }
}

private struct NewSessionRow: View {
    let target: LauncherModel.NewSessionTarget
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "plus.circle.fill").foregroundStyle(.tint)
            Text("Новая сессия").fontWeight(.medium)
            Text(target.label).font(.caption).foregroundStyle(.secondary)
            Spacer()
            Text((target.folder as NSString).abbreviatingWithTildeInPath)
                .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(isSelected ? Color.accentColor.opacity(0.22) : .clear, in: .rect(cornerRadius: 8))
        .contentShape(Rectangle())
    }
}

private struct GroupRow: View {
    let info: LauncherModel.GroupInfo
    let isSelected: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(info.name).fontWeight(.semibold)
            Text(details).font(.caption).foregroundStyle(.secondary)
            Spacer()
            Text("›").foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .padding(.top, 10)
        .padding(.bottom, 6)
        .background(isSelected ? Color.accentColor.opacity(0.22) : .clear, in: .rect(cornerRadius: 8))
        .contentShape(Rectangle())
    }

    private var details: String {
        var parts = ["\(info.total) сессий"]
        if info.working > 0 { parts.append("\(info.working) работает") }
        if info.waiting > 0 { parts.append("\(info.waiting) ждут") }
        return parts.joined(separator: " · ")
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
