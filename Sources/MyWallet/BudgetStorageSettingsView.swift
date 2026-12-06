import AppKit
import SwiftUI

@MainActor
enum BudgetFolderPicker {
    static func choose() -> URL? {
        let panel = NSOpenPanel()
        panel.title = "Wybierz folder budżetu w iCloud Drive"
        panel.message = "Aplikacja będzie odczytywać i zapisywać budget.json w tym folderze."
        panel.prompt = "Wybierz folder"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        return panel.runModal() == .OK ? panel.url : nil
    }
}

struct BudgetStorageSettingsView: View {
    @EnvironmentObject private var store: BudgetStore
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Miejsce przechowywania danych").font(.title2.bold())
            Text(store.usesSelectedFolder ? "Wybrany folder" : "Lokalny katalog aplikacji")
                .foregroundStyle(.secondary)
            Text(store.budgetFilePath).font(.caption).textSelection(.enabled)
            Text("Wybierz folder w iCloud Drive. Jeśli nie ma w nim budget.json, aplikacja skopiuje bieżący budżet. Lokalny plik pozostanie na komputerze. Na drugim Macu wskaż ten sam folder.")
                .foregroundStyle(.secondary)
            HStack {
                Button("Wybierz folder…") {
                    guard let url = BudgetFolderPicker.choose() else { return }
                    Task {
                        do { try await store.useBudgetFolder(url) }
                        catch { self.error = error.localizedDescription }
                    }
                }
                .buttonStyle(.borderedProminent)
                if store.usesSelectedFolder {
                    Button("Wróć do danych lokalnych") {
                        do { try store.useLocalBudget() }
                        catch { self.error = error.localizedDescription }
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 10))
        .alert("Nie udało się zmienić folderu", isPresented: Binding(
            get: { error != nil }, set: { if !$0 { error = nil } }
        )) { Button("OK") { error = nil } } message: { Text(error ?? "") }
    }
}
