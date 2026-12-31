import SwiftUI

/// Tabulka proměnných `zapnuto / název / hodnota / 🔒 / smazat`; psaní do posledního řádku přidá nový.
/// Tajná hodnota se zobrazuje jako `••••`, dokud není zapnuto „Zobrazit hodnoty“.
struct VarsEditor: View {
    @Environment(\.appFonts) private var fonts
    @Binding var vars: [Var]
    var reveal: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.xs) {
            HStack(spacing: Metrics.sm) {
                Color.clear.frame(width: 16, height: 1)
                Text(t("kv.name")).padding(.leading, Metrics.sm).frame(maxWidth: .infinity, alignment: .leading)
                Text(t("kv.value")).padding(.leading, Metrics.sm).frame(maxWidth: .infinity, alignment: .leading)
                Color.clear.frame(width: 20, height: 1)
                Color.clear.frame(width: 16, height: 1)
            }
            .font(fonts.small).foregroundStyle(.secondary)
            ForEach(0...vars.count, id: \.self) { row($0) }
        }
    }

    @ViewBuilder private func row(_ i: Int) -> some View {
        let ghost = i >= vars.count
        let buf = binding(i)
        HStack(spacing: Metrics.sm) {
            Toggle("", isOn: buf.enabled).labelsHidden().toggleStyle(.checkbox)
                .frame(width: 16).opacity(ghost ? 0 : 1).disabled(ghost)
            TextField("", text: buf.name, prompt: ghost ? Text(t("kv.name")) : nil)
                .textFieldStyle(.roundedBorder).font(fonts.code)
            Group {
                if buf.wrappedValue.secret && !reveal {
                    SecureField("", text: buf.value).textFieldStyle(.roundedBorder).font(fonts.code)
                } else {
                    TextField("", text: buf.value, prompt: ghost ? Text(t("kv.value")) : nil)
                        .textFieldStyle(.roundedBorder).font(fonts.code)
                }
            }
            Toggle(isOn: buf.secret) { Image(systemName: buf.wrappedValue.secret ? "lock.fill" : "lock.open") }
                .toggleStyle(.button).buttonStyle(.borderless)
                .frame(width: 20).opacity(ghost ? 0 : 1).disabled(ghost)
                .iconHelp(t("envs.secret"))
            Button {
                vars.remove(at: i)
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(.borderless).foregroundStyle(.secondary)
            .frame(width: 16).opacity(ghost ? 0 : 1).disabled(ghost)
            .iconHelp(t("kv.delete"))
        }
        .opacity(buf.wrappedValue.enabled || ghost ? 1 : 0.55)
    }

    /// Duch řádek se stane skutečným při prvním zápisu (stejný index → pole neztratí fokus).
    private func binding(_ i: Int) -> Binding<Var> {
        Binding(
            get: { i < vars.count ? vars[i] : Var() },
            set: { val in
                if i < vars.count { vars[i] = val } else if val != Var() { vars.append(val) }
            })
    }
}
