import SwiftUI

/// Řádek nastavení s hodnotou a šipkou doprava. Klik otevře list s polem, jako osobní údaje v Nastavení systému.
struct EditRow: View {
    let title: String
    let value: String
    var placeholder = ""
    var hint: String?
    /// Zda jde zadaný text uložit.
    var isValid: (String) -> Bool = { _ in true }
    let save: (String) -> Void

    @State private var editing = false
    @State private var draft = ""

    var body: some View {
        Button {
            draft = value
            editing = true
        } label: {
            LabeledContent(title) {
                HStack(spacing: 6) {
                    Text(value.isEmpty ? placeholder : value)
                        .lineLimit(1).truncationMode(.tail).foregroundStyle(.secondary)
                    Image(systemName: "chevron.right")
                        .font(AppFonts.icon(11, weight: .semibold)).foregroundStyle(.tertiary)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $editing) { sheet }
    }

    private var sheet: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    TextField(title, text: $draft, prompt: Text(placeholder))
                } footer: {
                    if let hint { Text(hint) }
                }
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button(t("common.cancel"), role: .cancel) { editing = false }
                    .keyboardShortcut(.cancelAction)
                Button(t("common.save")) {
                    save(draft)
                    editing = false
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!isValid(draft))
            }
            .padding([.horizontal, .bottom])
        }
        .frame(width: 420)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Výběr z pevných kroků (nabídka se šipkami nahoru a dolů), volitelně s popisem pod názvem.
/// Aktuální hodnota mimo kroky se v nabídce zobrazí také.
struct StepPicker: View {
    @Environment(\.appFonts) private var fonts
    let title: String
    var detail: String?
    @Binding var value: Int
    let steps: [Int]
    let label: (Int) -> String

    private var options: [Int] { (steps + (steps.contains(value) ? [] : [value])).sorted() }

    var body: some View {
        LabeledContent {
            Picker(title, selection: $value) {
                ForEach(options, id: \.self) { Text(label($0)).tag($0) }
            }
            .labelsHidden()
            .fixedSize()
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let detail { Text(detail).font(fonts.small).foregroundStyle(.secondary) }
            }
        }
    }
}
