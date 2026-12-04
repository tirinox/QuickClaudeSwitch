import AppKit
import KeyboardShortcuts
import SwiftUI

struct SettingsView: View {
    var body: some View {
        TabView {
            ProjectsSettingsView()
                .tabItem { Label("Проекты", systemImage: "folder") }
            HotkeysSettingsView()
                .tabItem { Label("Хоткеи", systemImage: "keyboard") }
            StatusSettingsView()
                .tabItem { Label("Статусы", systemImage: "waveform.path.ecg") }
        }
        .frame(width: 720, height: 520)
    }
}

private struct HotkeysSettingsView: View {
    var body: some View {
        Form {
            KeyboardShortcuts.Recorder("Хоткей 1 — показать окно:", name: .showLauncher)
            KeyboardShortcuts.Recorder("Хоткей 2 — показать окно:", name: .showLauncherAlt)
        }
        .padding(20)
    }
}

/// Installs or removes our Claude Code hooks: they add "waiting for permission" and instant status changes.
private struct StatusSettingsView: View {
    @State private var installed = HooksInstaller.isInstalled()
    @State private var message: String?
    @State private var isError = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Circle().fill(installed ? .green : .gray).frame(width: 10, height: 10)
                Text("Хуки Claude Code: \(installed ? "установлены" : "не установлены")").font(.headline)
                Spacer()
                Button(installed ? "Удалить" : "Установить", action: toggle)
                    .buttonStyle(.borderedProminent)
            }
            Text("""
                Без хуков статус берётся только из файлов приложения Claude: не видно, что сессия ждёт \
                разрешения, и смена статуса приходит позже. Хуки дописываются в ~/.claude/settings.json \
                (перед этим рядом кладётся резервная копия) и действуют в сессиях, начатых или \
                продолженных после установки.
                """)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let message {
                Text(message)
                    .foregroundStyle(isError ? .red : .secondary)
                    .textSelection(.enabled)
            }
            Spacer()
        }
        .padding(20)
        .onAppear { installed = HooksInstaller.isInstalled() }
    }

    private func toggle() {
        do {
            let backup = installed ? try HooksInstaller.uninstall() : try HooksInstaller.install()
            installed = HooksInstaller.isInstalled()
            isError = false
            message = backup.map { "Резервная копия: \(($0.path(percentEncoded: false) as NSString).abbreviatingWithTildeInPath)" }
        } catch {
            isError = true
            message = "Не получилось: \(error.localizedDescription). settings.json не изменён."
        }
    }
}

/// Edits projects.json; every change is saved at once, and the launcher reads it on its next show.
private struct ProjectsSettingsView: View {
    @State private var projects: [Project] = []
    @State private var environments: [ClaudeEnvironment] = []
    @State private var selection: Int?
    @State private var loadError: String?
    @State private var saveError: String?

    var body: some View {
        Group {
            if let loadError {
                brokenFile(loadError)
            } else {
                editor
            }
        }
        .padding(20)
        .onAppear(perform: load)
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 16) {
                projectList
                if let index = selection, projects.indices.contains(index) {
                    ProjectDetail(project: $projects[index], index: index, projects: $projects, environments: environments)
                } else {
                    Text("Выбери проект слева")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            unassignedBar
            if let saveError {
                Text("Не удалось сохранить: \(saveError)").foregroundStyle(.red).font(.caption)
            }
        }
        .onChange(of: projects) { save() }
    }

    private var projectList: some View {
        VStack(spacing: 0) {
            List(selection: $selection) {
                ForEach(projects.indices, id: \.self) { index in
                    HStack {
                        Text(projects[index].name)
                        Spacer()
                        if index < 9 {
                            Text("⌥\(index + 1)").foregroundStyle(.secondary).monospacedDigit()
                        }
                    }
                    .tag(index)
                }
                .onMove(perform: move)
            }
            .listStyle(.bordered)
            HStack(spacing: 0) {
                Button { add() } label: { Image(systemName: "plus").frame(width: 24, height: 20) }
                    .help("Добавить проект")
                Button { remove() } label: { Image(systemName: "minus").frame(width: 24, height: 20) }
                    .help("Удалить проект")
                    .disabled(selection == nil)
                Spacer()
            }
            .buttonStyle(.borderless)
            .padding(.top, 4)
            Text("Порядок = номер ⌥1–9.\nПеретаскивай, чтобы поменять.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 4)
        }
        .frame(width: 200)
    }

    @ViewBuilder
    private var unassignedBar: some View {
        let loose = projects.unassigned(environments)
        if !loose.isEmpty {
            HStack(spacing: 8) {
                Text("Окружения без проекта:").foregroundStyle(.orange).font(.callout.weight(.semibold))
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(loose, id: \.id) { env in
                            if let index = selection, projects.indices.contains(index) {
                                Button("\(env.name) → в «\(projects[index].name)»") { projects.assign(env, to: index) }
                            } else {
                                Text(env.name).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
    }

    private func brokenFile(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Файл проектов с ошибкой").font(.headline)
            Text(ProjectConfig.url.path(percentEncoded: false)).font(.system(.body, design: .monospaced))
            Text(message).foregroundStyle(.secondary)
            Text("Исправь файл или удали его — тогда он создастся заново. Пока он с ошибкой, здесь ничего не меняется, чтобы не затереть твою правку.")
                .foregroundStyle(.secondary)
            HStack {
                Button("Показать в Finder") { NSWorkspace.shared.activateFileViewerSelecting([ProjectConfig.url]) }
                Button("Перечитать", action: load)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: Actions

    private func load() {
        environments = ClaudeEnvironment.load().sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        do {
            projects = try ProjectConfig.loadForEditing(environments: environments)
            loadError = nil
            if selection == nil, !projects.isEmpty { selection = 0 }
        } catch {
            loadError = error.localizedDescription
        }
    }

    private func save() {
        guard loadError == nil else { return }
        do {
            try ProjectConfig.save(projects)
            saveError = nil
        } catch {
            saveError = error.localizedDescription
        }
    }

    private func add() {
        projects.append(Project(name: "Новый проект"))
        selection = projects.count - 1
    }

    private func remove() {
        guard let index = selection, projects.indices.contains(index) else { return }
        projects.remove(at: index)
        selection = projects.isEmpty ? nil : min(index, projects.count - 1)
    }

    private func move(from source: IndexSet, to destination: Int) {
        let moved = selection.map { projects[$0] }
        projects.move(fromOffsets: source, toOffset: destination)
        if let moved { selection = projects.firstIndex(of: moved) }
    }
}

private struct ProjectDetail: View {
    @Binding var project: Project
    let index: Int
    @Binding var projects: [Project]
    let environments: [ClaudeEnvironment]

    var body: some View {
        Form {
            TextField("Название", text: $project.name)

            Section("Окружения") {
                if environments.isEmpty {
                    Text("Окружения Claude не найдены").foregroundStyle(.secondary)
                }
                ForEach(environments, id: \.id) { env in
                    Toggle(isOn: binding(for: env)) {
                        HStack {
                            Text(env.name).font(.system(.body, design: .monospaced))
                            Spacer()
                            Text(note(for: env)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
            }

            Section {
                ForEach(project.folders, id: \.self) { folder in
                    HStack {
                        Text(folder).font(.system(.body, design: .monospaced))
                        Spacer()
                        Button {
                            project.folders.removeAll { $0 == folder }
                        } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.borderless)
                            .help("Убрать папку")
                    }
                }
                Button("Добавить папку…", action: addFolder)
            } header: {
                Text("Дополнительные папки")
            } footer: {
                Text("Для сессий, запущенных не из окружения. Вложенные папки тоже попадают в проект.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private func binding(for env: ClaudeEnvironment) -> Binding<Bool> {
        Binding {
            projects.owner(of: env) == index
        } set: { isOn in
            if isOn { projects.assign(env, to: index) } else { projects.unassign(env) }
        }
    }

    private func note(for env: ClaudeEnvironment) -> String {
        if let owner = projects.owner(of: env), owner != index { return "в «\(projects[owner].name)»" }
        return env.cwd.isEmpty ? "папка не задана" : (env.cwd as NSString).abbreviatingWithTildeInPath
    }

    private func addFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Добавить"
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            let path = (url.path(percentEncoded: false) as NSString).abbreviatingWithTildeInPath
            let trimmed = path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
            if !project.folders.contains(trimmed) { project.folders.append(trimmed) }
        }
    }
}
