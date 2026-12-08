import SwiftUI

extension View {
    /// Fragt per Alert nach einem Namen, solange `target` gesetzt ist, z. B. zum Benennen eines Favoriten.
    /// Leere Namen werden nicht übernommen.
    func nameAlert<Target>(
        _ title: String,
        for target: Binding<Target?>,
        initialName: @escaping (Target) -> String,
        onSave: @escaping (Target, String) -> Void
    ) -> some View {
        modifier(NameAlert(title: title, target: target, initialName: initialName, onSave: onSave))
    }
}

private struct NameAlert<Target>: ViewModifier {
    let title: String
    @Binding var target: Target?
    let initialName: (Target) -> String
    let onSave: (Target, String) -> Void

    @State private var name = ""

    func body(content: Content) -> some View {
        content
            .onChange(of: target != nil) { _, isPresented in
                if isPresented, let target { name = initialName(target) }
            }
            .alert(title, isPresented: isPresented) {
                TextField("Name", text: $name)
                Button("Sichern") {
                    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    if let target, !trimmed.isEmpty { onSave(target, trimmed) }
                    target = nil
                }
                Button("Abbrechen", role: .cancel) { target = nil }
            }
    }

    private var isPresented: Binding<Bool> {
        Binding(get: { target != nil }, set: { if !$0 { target = nil } })
    }
}
