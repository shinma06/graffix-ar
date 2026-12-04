import SwiftUI

/// 缶のノズルを正面から見た形。切り欠き・噴射口・肩の色で5種を区別する。
private struct CapFace: View {
    let cap: SprayCapF
    var body: some View {
        let color: Color = switch cap {
        case .nyFat: StreetTheme.emerald; case .astroFat: StreetTheme.magenta
        case .skinny: StreetTheme.amber; case .needle: StreetTheme.cyan; case .calligraphy: StreetTheme.violet
        }
        ZStack {
            Ellipse().fill(.linearGradient(colors: [.white, .gray, StreetTheme.slate], startPoint: .topLeading, endPoint: .bottomTrailing))
            RoundedRectangle(cornerRadius: 5).fill(.linearGradient(colors: [color, color.opacity(0.55)], startPoint: .top, endPoint: .bottom))
                .frame(width: 26, height: 24)
            Capsule().fill(StreetTheme.asphalt)
                .frame(width: cap == .needle ? 3 : cap == .astroFat ? 10 : 6, height: cap == .calligraphy ? 10 : 5)
                .offset(y: 3)
        }.frame(width: 42, height: 32).accessibilityHidden(true)
    }
}

struct CanCapWheel: View {
    let studio: SprayStudio
    let detail: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if detail { Text("キャップ").font(.headline) }
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach([SprayCapF.nyFat, .astroFat, .skinny, .needle, .calligraphy], id: \.self) { cap in
                        let selected = studio.virtual.can.cap == cap
                        Button { studio.choose(cap) } label: {
                            VStack(spacing: 3) {
                                CapFace(cap: cap)
                                Text(cap.studioName).font(StreetTheme.telemetry)
                            }.padding(.horizontal, 8).padding(.vertical, 6)
                                .frame(minWidth: 54, minHeight: 56)
                                .foregroundStyle(selected ? StreetTheme.cyan : StreetTheme.chrome)
                                .background(selected ? StreetTheme.slate : StreetTheme.inset, in: RoundedRectangle(cornerRadius: 9))
                                .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(selected ? StreetTheme.cyan : StreetTheme.hairline) }
                        }.buttonStyle(.plain).accessibilityLabel(cap.studioName)
                            .accessibilityAddTraits(selected ? .isSelected : []).accessibilityIdentifier("spray.cap." + cap.key)
                    }
                }
            }.scrollIndicators(.hidden)
            if detail {
                Text("仕上げ").font(.headline)
                LazyVGrid(columns: [.init(.adaptive(minimum: 110))], alignment: .leading, spacing: 6) {
                    ForEach([FinishF.matte, .chrome, .gloss, .neonLuminous, .uvNight, .plasma], id: \.self) { finish in
                        let selected = studio.finish == finish
                        Button { Task { await studio.perform(.finish(finish)) } } label: {
                            Label(finish.label, systemImage: finish.symbol)
                        }.buttonStyle(StreetControlStyle(tint: finish == .uvNight || finish == .plasma ? StreetTheme.violet : StreetTheme.cyan,
                                                        filled: selected))
                            .accessibilityIdentifier("spray.finish." + String(describing: finish).lowercased())
                            .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                Text("インク").font(.headline)
                ScrollView(.horizontal) {
                    HStack(spacing: 2) {
                        if let reward = studio.reward {
                            swatch(Color(ink: reward.color), label: reward.title, id: "reward",
                                   selected: studio.virtual.can.customColor == reward.color) {
                                Task { do { try await studio.equip(reward) } catch { studio.error = error.streetMessage } }
                            }
                        }
                        ForEach(supportedSprayColors(), id: \.id) { ink in
                            swatch(Color(ink: ink.rgba), label: ink.id.label, id: String(describing: ink.id).lowercased(),
                                   selected: studio.virtual.can.customColor == nil && studio.virtual.can.color == ink.id) {
                                studio.choose(ink.id)
                            }
                        }
                    }
                }.scrollIndicators(.hidden)
            }
        }
    }

    private func swatch(_ color: Color, label: String, id: String, selected: Bool, choose: @escaping () -> Void) -> some View {
        Button(action: choose) {
            Circle().fill(color).frame(width: 27, height: 27)
                .overlay { Circle().stroke(StreetTheme.chrome.opacity(0.6)) }
                .padding(5).overlay { if selected { Circle().strokeBorder(StreetTheme.cyan, lineWidth: 2) } }
                .frame(minWidth: 44, minHeight: 44)
        }.buttonStyle(.plain).accessibilityLabel(label).accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityIdentifier("spray.color." + id)
    }
}

extension SprayCapF {
    var key: String { String(describing: self).lowercased() }
    var studioName: String {
        switch self { case .nyFat: "NY Fat"; case .astroFat: "Astro Fat"; case .skinny: "Skinny"
        case .needle: "Needle"; case .calligraphy: "Calligraphy" }
    }
}
