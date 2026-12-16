import SwiftUI

/// The sidebar menu that shows the active context and switches, adds and manages contexts.
struct ContextSwitcher: View {
    @EnvironmentObject private var store: BudgetStore
    @State private var addingContext = false
    @State private var managingContexts = false

    var body: some View {
        let active = store.activeContext
        Menu {
            ForEach(store.contexts) { context in
                Toggle(isOn: Binding(
                    get: { context.id == store.activeContextID },
                    set: { if $0 { store.switchContext(to: context.id) } }
                )) {
                    Label(context.name, systemImage: context.kind.symbol)
                }
            }
            Divider()
            Button("Dodaj kontekst…") { addingContext = true }
            Button("Zarządzaj kontekstami…") { managingContexts = true }
        } label: {
            Label(active.name, systemImage: active.kind.symbol)
        }
        .menuStyle(.borderlessButton)
        .disabled(!store.canChangeContexts)
        .help(store.contextChangeBlockedReason ?? "Zmień kontekst finansów")
        .accessibilityLabel("Kontekst: \(active.name)")
        .sheet(isPresented: $addingContext) { AddContextSheet() }
        .sheet(isPresented: $managingContexts) { ManageContextsSheet() }
    }
}

/// Adds a business context; the new context starts empty with the current month and becomes active.
struct AddContextSheet: View {
    @EnvironmentObject private var store: BudgetStore
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var kind: FinanceContextKind = .soleProprietorship
    @State private var addFailed = false

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Dodaj kontekst").font(.title2.bold())
            TextField("Nazwa", text: $name)
            Picker("Rodzaj", selection: $kind) {
                ForEach([FinanceContextKind.soleProprietorship, .limitedCompany], id: \.self) { kind in
                    Label(kind.title, systemImage: kind.symbol).tag(kind)
                }
            }
            Text("Nowy kontekst ma osobne, puste dane z bieżącym miesiącem.")
                .font(.caption).foregroundStyle(.secondary)
            if addFailed {
                Text("Nie udało się dodać kontekstu. \(store.errorMessage ?? "Spróbuj ponownie.")")
                    .font(.caption).foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Anuluj") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Dodaj") {
                    // A failed save keeps the sheet open, so the user sees why nothing was added.
                    if store.addContext(name: trimmedName, kind: kind) != nil { dismiss() } else { addFailed = true }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(trimmedName.isEmpty || !store.canChangeContexts)
            }
        }
        .padding(24)
        .frame(width: 420)
        .onChange(of: name) { addFailed = false }
        .onChange(of: kind) { addFailed = false }
    }
}

/// Shared by the rows of one context list. Once the list is closed with Esc, names still being
/// edited are dropped instead of saved.
@MainActor final class ContextRenameSession {
    var discardsDrafts = false
}

/// Lists contexts with inline rename and removal of contexts other than the personal one.
struct ManageContextsView: View {
    @EnvironmentObject private var store: BudgetStore
    @State private var contextPendingDeletion: FinanceContext?
    var renameSession = ContextRenameSession()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Konteksty").font(.title2.bold())
            Text("Każdy kontekst ma osobne dane. Kontekstu prywatnego nie można usunąć.")
                .foregroundStyle(.secondary)
            VStack(spacing: 0) {
                ForEach(store.contexts) { context in
                    ContextRow(context: context, session: renameSession) { contextPendingDeletion = context }
                    Divider()
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 10))
        .disabled(!store.canChangeContexts)
        .confirmationDialog("Usunąć kontekst „\(contextPendingDeletion?.name ?? "")”?", isPresented: Binding(
            get: { contextPendingDeletion != nil },
            set: { if !$0 { contextPendingDeletion = nil } }
        ), titleVisibility: .visible) {
            Button("Usuń kontekst", role: .destructive) {
                if let contextPendingDeletion { store.removeContext(id: contextPendingDeletion.id) }
                contextPendingDeletion = nil
            }
            Button("Anuluj", role: .cancel) { contextPendingDeletion = nil }
        } message: { Text("Wszystkie dane tego kontekstu zostaną usunięte bezpowrotnie.") }
    }
}

private struct ContextRow: View {
    @EnvironmentObject private var store: BudgetStore
    let context: FinanceContext
    let session: ContextRenameSession
    let onDelete: () -> Void
    @State private var draft: String
    @FocusState private var editing: Bool

    init(context: FinanceContext, session: ContextRenameSession, onDelete: @escaping () -> Void) {
        self.context = context
        self.session = session
        self.onDelete = onDelete
        _draft = State(initialValue: context.name)
    }

    var body: some View {
        HStack {
            Image(systemName: context.kind.symbol)
                .frame(width: 20)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField("Nazwa kontekstu", text: $draft)
                .textFieldStyle(.roundedBorder)
                .focused($editing)
                .onSubmit(commit)
                .accessibilityLabel("Nazwa kontekstu: \(context.name)")
            Text(context.kind.title)
                .foregroundStyle(.secondary)
                .frame(width: 140, alignment: .leading)
            if context.id != FinanceContext.personalID {
                Button(role: .destructive, action: onDelete) { Image(systemName: "trash") }
                    .help("Usuń kontekst")
                    .accessibilityLabel("Usuń kontekst: \(context.name)")
            }
        }
        .padding(.vertical, 8)
        // A name is saved on Return, when the field loses focus or when the list closes (Gotowe),
        // but not when the list is closed with Esc.
        .onChange(of: editing) { _, isEditing in if !isEditing && !session.discardsDrafts { commit() } }
        .onChange(of: context.name) { _, name in if !editing { draft = name } }
        .onDisappear { if !session.discardsDrafts && draft != context.name { commit() } }
    }

    private func commit() {
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != context.name, store.renameContext(id: context.id, to: trimmed) else {
            draft = context.name
            return
        }
        draft = trimmed
    }
}

/// `ManageContextsView` opened from the sidebar menu.
private struct ManageContextsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var renameSession = ContextRenameSession()

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            ManageContextsView(renameSession: renameSession)
            HStack {
                Spacer()
                Button("Gotowe") { dismiss() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 560)
        // Esc closes the list and drops a name still being edited.
        .onExitCommand {
            renameSession.discardsDrafts = true
            dismiss()
        }
    }
}
