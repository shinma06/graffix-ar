import MapKit
import SwiftUI

public typealias DropF = WallDropF

struct StreetRadarSnapshot {
    private(set) var walls: [WorkId: StreetPiece] = [:]

    @MainActor static func read(from store: StreetAppStore) async throws -> Self {
        var snapshot = Self()
        for piece in try await store.nearbyPieces(limit: store.spots.count, includingFaded: true) {
            snapshot.walls[piece.workId] = piece
        }
        return snapshot
    }

    func piece(at spot: SpotF) -> StreetPiece? { spot.workId.flatMap { walls[$0] } }

    @MainActor func spots(_ filter: StreetMapFilter, in store: StreetAppStore) -> [SpotF] {
        switch filter {
        case .liveDrops:
            store.spots.filter { piece(at: $0)?.windowStatus?.liveWindow == true }
        case .openWalls:
            store.mapSpots(filter).filter { !$0.practiceOnly }
        default:
            store.mapSpots(filter)
        }
    }

    func activeCount(at spot: SpotF) -> Int {
        walls.values.filter { $0.spot?.position == spot.position && $0.freshness.opacityBps > 0 }.count
    }
}

public struct StreetMapScreen: View {
    let store: StreetAppStore
    let onOpenSpotInStreet: (SpotF) -> Void
    let onOpenDropInStreet: (DropF) -> Void
    @State private var filter = StreetMapFilter.all
    @State private var snapshot = StreetRadarSnapshot()
    @State private var camera = MapCameraPosition.automatic
    @State private var showingList = false
    @State private var selection: Selection?
    @State private var locating = false
    @State private var error: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase

    private struct Selection: Identifiable { let spot: SpotF; var id: SpotId { spot.id } }
    private struct RadarRequest: Equatable {
        let spots: [SpotF]
        let position: GeoPointF?
        let locker: LockerF
        let active: Bool
    }

    public init(store: StreetAppStore, onOpenSpotInStreet: @escaping (SpotF) -> Void,
                onOpenDropInStreet: @escaping (DropF) -> Void) {
        self.store = store
        self.onOpenSpotInStreet = onOpenSpotInStreet
        self.onOpenDropInStreet = onOpenDropInStreet
    }

    public var body: some View {
        let spots = snapshot.spots(filter, in: store)
        let position = store.location.fix?.position
        VStack(spacing: 0) {
            Group {
                if showingList {
                    locationList(spots)
                } else {
                    Map(position: $camera) {
                        ForEach(spots, id: \.id) { spot in
                            let window = snapshot.piece(at: spot)?.windowStatus
                            Annotation(spot.title, coordinate: spot.radarCoordinate) {
                                Button { selection = Selection(spot: spot) } label: {
                                    DropBeaconAnnotation(spot: spot, window: window)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("\(spot.title)、\(spot.radarAppearance(window: window).label)")
                                .accessibilityIdentifier("map.pin.\(spot.id)")
                            }
                            .annotationTitles(.hidden)
                        }
                    }
                    .mapStyle(.standard(elevation: .realistic, emphasis: .muted, pointsOfInterest: .excludingAll))
                    .mapControls { MapScaleView() }
                    .accessibilityIdentifier("map.region")
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                MapFilterBar(filter: $filter, spots: store.spots, jump: { focus($0.radarCoordinate) }, locate: locate)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .shadow(color: .black.opacity(0.35), radius: 5, y: 2)
            }
            HStack(spacing: 12) {
                Label("\(spots.count) 地点", systemImage: "mappin.and.ellipse")
                    .monospacedDigit()
                Spacer()
                Button {
                    showingList.toggle()
                } label: {
                    Label(showingList ? "地図に戻る" : "地点一覧", systemImage: showingList ? "map" : "list.bullet")
                }
                .buttonStyle(CatalogButtonStyle())
                .accessibilityIdentifier("map.list")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .background(Color.catalogAsphalt)
        }
        .background(Color.catalogAsphalt)
        .foregroundStyle(Color.catalogSilver)
        .tint(Color.catalogCyan)
        .preferredColorScheme(.dark)
        .onChange(of: position) { _, new in
            if locating, let new { focus(.init(latitude: new.lat, longitude: new.lon)) }
        }
        .onChange(of: store.location.authorization) { _, status in
            if locating && (status == .denied || status == .restricted) { locationUnavailable() }
        }
        .onChange(of: store.location.error?.localizedDescription) { _, message in
            if locating, message != nil { locationUnavailable() }
        }
        .task(id: RadarRequest(spots: store.spots, position: position, locker: store.locker, active: phase == .active)) {
            guard phase == .active else { return }
            do {
                while !Task.isCancelled {
                    let current = try await StreetRadarSnapshot.read(from: store)
                    try Task.checkCancellation()
                    snapshot = current
                    try await Task.sleep(for: .seconds(30))
                }
            } catch where !Task.isCancelled { self.error = "地点の開催状況を取得できませんでした。" }
            catch {}
        }
        .sheet(item: $selection) { selected in
            SpotDetailSheet(store: store, spot: selected.spot, snapshot: snapshot, onOpenSpotInStreet: { spot in
                selection = nil
                onOpenSpotInStreet(spot)
            }, onOpenDropInStreet: { drop in
                selection = nil
                onOpenDropInStreet(drop)
            })
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .alert("地図のお知らせ", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("閉じる", role: .cancel) {}
        } message: { Text(error ?? "") }
    }

    private func focus(_ coordinate: CLLocationCoordinate2D) {
        locating = false
        showingList = false
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.35)) {
            camera = .region(MKCoordinateRegion(center: coordinate, latitudinalMeters: 1700, longitudinalMeters: 1700))
        }
    }

    private func locate() {
        if let position = store.location.fix?.position {
            focus(.init(latitude: position.lat, longitude: position.lon))
            return
        }
        #if DEBUG && targetEnvironment(simulator)
        if store.isSimulation {
            error = "地点シートの「ここへテレポート」で現在地を選べます。"
            return
        }
        #endif
        if store.location.authorization == .denied || store.location.authorization == .restricted {
            locationUnavailable()
        } else {
            locating = true
            store.location.requestLocation()
        }
    }

    private func locationUnavailable() {
        locating = false
        error = "現在地を取得できません。都市名から壁を探せます。"
    }

    private func locationList(_ spots: [SpotF]) -> some View {
        ScrollView {
            LazyVStack(spacing: 10) {
                ForEach(spots, id: \.id) { spot in
                    let appearance = spot.radarAppearance(window: snapshot.piece(at: spot)?.windowStatus)
                    Button { selection = Selection(spot: spot) } label: {
                        HStack(spacing: 14) {
                            Image(systemName: appearance.symbol).foregroundStyle(appearance.tint)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(spot.title).font(.headline)
                                Text(spot.practiceOnly ? "\(appearance.label) ・ 練習地点" : appearance.label)
                                    .font(.subheadline)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                        }
                        .catalogPanel()
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("map.row.\(spot.id)")
                }
                if spots.isEmpty {
                    ContentUnavailableView("該当する地点はありません", systemImage: "mappin.slash")
                }
            }
            .padding(12)
        }
    }
}
