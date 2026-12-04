import SwiftUI

struct LayerStackDrawer: View {
    let studio: SprayStudio
    @Environment(\.dismiss) private var dismiss
    @State private var role: RoleF = .fill
    @State private var busy = false
    @State private var message: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                StreetSectionHeader(title: "Layers", caption: "塗膜  \(studio.layers.count) / 32") {
                    StreetIcon(title: "閉じる", symbol: "xmark", id: "spray.layers.close") { dismiss() }
                }
                Text("追加する層の役割").font(.headline)
                LazyVGrid(columns: [.init(.adaptive(minimum: 86))], spacing: 6) {
                    ForEach([RoleF.base, .fill, .outline, .highlight, .tag, .accent], id: \.self) { value in
                        Button(value.label) { role = value }
                            .buttonStyle(StreetControlStyle(tint: StreetTheme.violet, filled: role == value))
                            .accessibilityAddTraits(role == value ? .isSelected : [])
                            .accessibilityIdentifier("spray.role." + String(describing: value).lowercased())
                    }
                }
                Button { edit(.add(role, studio.finish)) } label: { Label("レイヤーを追加", systemImage: "plus") }
                    .buttonStyle(StreetControlStyle(tint: StreetTheme.cyan, filled: true))
                    .accessibilityIdentifier("spray.layers.add")
                VStack(spacing: 8) {
                    ForEach(Array(studio.layers.enumerated().reversed()), id: \.element.id) { index, layer in
                        VStack(alignment: .leading, spacing: 3) {
                            Button { edit(.select(layer.id)) } label: {
                                HStack {
                                    Image(systemName: layer.finish.symbol).foregroundStyle(StreetTheme.violet)
                                    Text(layer.role.label).font(.headline)
                                    Spacer()
                                    Text(layer.finish.label).font(StreetTheme.telemetry)
                                    if studio.selected == layer.id { Image(systemName: "checkmark.circle.fill").foregroundStyle(StreetTheme.cyan) }
                                }.frame(minHeight: 44).contentShape(Rectangle())
                            }.buttonStyle(.plain).accessibilityAddTraits(studio.selected == layer.id ? .isSelected : [])
                                .accessibilityIdentifier("spray.layer.\(layer.id).select")
                            HStack(spacing: 7) {
                                StreetIcon(title: layer.visible ? "非表示にする" : "表示する", symbol: layer.visible ? "eye" : "eye.slash",
                                           id: "spray.layer.\(layer.id).visible") { edit(.visible(layer.id, !layer.visible)) }
                                    .accessibilityValue(layer.visible ? "表示" : "非表示")
                                StreetIcon(title: "前面へ", symbol: "arrow.up", id: "spray.layer.\(layer.id).forward") {
                                    edit(.move(layer.id, UInt8(index + 1)))
                                }.disabled(index == studio.layers.count - 1)
                                StreetIcon(title: "背面へ", symbol: "arrow.down", id: "spray.layer.\(layer.id).backward") {
                                    edit(.move(layer.id, UInt8(index - 1)))
                                }.disabled(index == 0)
                                Spacer()
                                StreetIcon(title: "層を削除", symbol: "trash", id: "spray.layer.\(layer.id).remove", tint: StreetTheme.magenta) {
                                    edit(.remove(layer.id))
                                }
                            }
                        }
                        .padding(10).background(StreetTheme.elevated, in: RoundedRectangle(cornerRadius: 13))
                        .overlay { RoundedRectangle(cornerRadius: 13).strokeBorder(studio.selected == layer.id ? StreetTheme.cyan : StreetTheme.hairline) }
                    }
                }.accessibilityElement(children: .contain).accessibilityIdentifier("spray.layers.list")
            }.padding(20)
        }
        .disabled(busy).presentationDragIndicator(.visible).presentationBackground(StreetTheme.inset)
        .streetError($message)
    }

    private func edit(_ action: VirtualLayerEdit) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do { try await studio.edit(action) } catch { message = error.streetMessage }
        }
    }
}
