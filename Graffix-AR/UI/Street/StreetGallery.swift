import Foundation
import Observation
import SwiftUI

struct StreetExhibit {
    let item: FeedItemF
    let profile: ProfileF
    let drop: WallDropF?
    let work: SavedWork
    let still: StreetWallSurface

    // カタログの展示場所に対応する表示素材。自由制作の壁はコンクリートから始める。
    static func material(for id: WorkId) -> WallMaterialF {
        switch id {
        case "tokyo-piece": .metalShutter
        case "london-piece": .brick
        default: .concrete
        }
    }

    static func city(for id: WorkId) -> String {
        switch id {
        case "tokyo-piece": "TOKYO"
        case "london-piece": "LONDON"
        case "nyc-piece": "NYC"
        case "berlin-piece": "BERLIN"
        default: "作品"
        }
    }
}

@MainActor @Observable
final class StreetGallery {
    private(set) var exhibit: StreetExhibit?
    private(set) var piece: StreetPiece?
    private(set) var replay: WallReplayController?
    private var replaySurface: StreetWallSurface?
    var surface: StreetWallSurface? { replaySurface ?? exhibit?.still }
    var style = StreetWallStyle() { didSet { updateEnvironment() } }

    func load(item: FeedItemF, store: StreetAppStore) async throws {
        closeReplay()
        exhibit = nil
        piece = nil
        async let artist = store.profile(id: item.creatorId)
        async let painting = store.savedWork(id: item.workId)
        let drop: WallDropF?
        if let id = item.dropId { drop = try await store.drop(id: id) } else { drop = nil }
        let (profile, work) = try await (artist, painting)
        let fresh = try await store.piece(workId: item.workId)
        let final = try await Self.completedFrame(work, id: item.workId)
        try Task.checkCancellation()
        // 同じ正方形の展示窓を静止画と再生が使う。編集の2 m窓は Spray の入力面が所有する。
        let still = try StreetWallSurface(wallWindow: Self.exhibitionWindow)
        style.material = StreetExhibit.material(for: item.workId)
        try still.present(final, replacesSurface: true, material: style.material, lighting: style.light.preset.mix)
        exhibit = StreetExhibit(item: item, profile: profile, drop: drop, work: work, still: still)
        piece = fresh
        updateEnvironment()
    }

    private static let exhibitionWindow = WallWindow(minU: -0.68, maxU: 0.68, minV: -0.68, maxV: 0.68)

    @concurrent private static func completedFrame(_ work: SavedWork, id: WorkId) async throws -> WallReplayFrameF {
        try work.wallReplayFrame(workId: id, tMs: .max)
    }

    func refresh(store: StreetAppStore) async throws {
        guard let id = exhibit?.item.workId else { return }
        let fresh = try await store.piece(workId: id)
        guard exhibit?.item.workId == id, !Task.isCancelled else { return }
        piece = fresh
        updateEnvironment()
    }

    func startReplay() throws {
        guard let exhibit else { return }
        closeReplay()
        let surface = try StreetWallSurface(wallWindow: Self.exhibitionWindow)
        let controller = WallReplayController(workId: exhibit.item.workId, work: exhibit.work, surface: surface)
        replaySurface = surface
        replay = controller
        updateEnvironment()
        controller.restart()
    }

    func closeReplay() {
        replay?.close()
        replay = nil
        replaySurface = nil
    }

    private func updateEnvironment() {
        guard let piece else { return }
        exhibit?.still.setEnvironment(material: style.material, light: style.light.preset, opacity: piece.freshness.opacityBps)
        replaySurface?.setEnvironment(material: style.material, light: style.light.preset, opacity: piece.freshness.opacityBps)
        if let replay {
            if replay.material != style.material { replay.material = style.material }
            if replay.lighting != style.light.preset { replay.lighting = style.light.preset }
        }
    }
}

struct StreetReplayControls: View {
    let replay: WallReplayController
    let close: () -> Void

    var body: some View {
        VStack(spacing: 4) {
            HStack {
                StreetIcon(title: replay.isPlaying ? "一時停止" : "再生", symbol: replay.isPlaying ? "pause.fill" : "play.fill",
                           id: "street.replay.pause", tint: StreetTheme.cyan, action: replay.togglePlayPause)
                ForEach(WallReplayController.Speed.allCases, id: \.self) { rate in
                    Button("×\(rate.rawValue)") { replay.setSpeed(rate) }
                        .buttonStyle(StreetControlStyle(tint: StreetTheme.cyan, filled: replay.speed == rate))
                        .accessibilityAddTraits(replay.speed == rate ? .isSelected : [])
                        .accessibilityIdentifier("street.replay.speed.\(rate.rawValue)")
                }
                Spacer()
                StreetIcon(title: "再生を閉じる", symbol: "xmark", id: "street.replay.close", action: close)
            }
            Slider(value: Binding(get: { Double(replay.positionMs) }, set: { replay.seek(toMs: UInt32($0)) }),
                   in: 0...max(1, Double(replay.durationMs)))
                .accessibilityLabel("壁上再生の位置")
                .accessibilityValue("\(Double(replay.positionMs) / 1000, specifier: "%.1f") 秒")
                .accessibilityIdentifier("street.replay.seek")
        }
        .padding(12).background(StreetTheme.asphalt, in: RoundedRectangle(cornerRadius: 16))
    }
}
