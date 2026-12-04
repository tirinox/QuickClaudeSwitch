import SwiftUI

struct LauncherView: View {
    @State private var query = ""
    @FocusState private var searchFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            TextField("Сессия, проект, ветка…", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 17))
                .focused($searchFocused)
                .padding(16)
            Divider()
            Text("Здесь будут сессии")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 960, height: 600)
        .onAppear { searchFocused = true }
    }
}
