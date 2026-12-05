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

    func spots(_ filter: StreetMapFilter, in candidates: [SpotF]) -> [SpotF] {
        switch filter {
        case .liveDrops:
            candidates.filter { piece(at: $0)?.windowStatus?.liveWindow == true }
        case .openWalls:
            candidates.filter { $0.kind == .legalWall && !$0.practiceOnly }
        default:
            candidates.filter { filter.kinds.contains($0.kind) }
        }
    }

    func activeCount(at spot: SpotF) -> Int {
        walls.values.filter { $0.spot?.position == spot.position && $0.freshness.opacityBps > 0 }.count
    }
}

struct RadarPin: Identifiable {
    let spot: SpotF
    let members: [SpotF]
    var id: SpotId { spot.id }

    static func group(_ spots: [SpotF]) -> [Self] {
        let groups = Dictionary(grouping: spots, by: \.position)
        var included = Set<GeoPointF>()
        return spots.compactMap { place in
            guard included.insert(place.position).inserted, let members = groups[place.position] else { return nil }
            return Self(spot: members.first { $0.kind != .myPieces } ?? place, members: members)
        }
    }
}

public struct StreetMapScreen: View {
    let store: StreetAppStore
    let onOpenSpotInStreet: (SpotF) -> Void
    let onOpenDropInStreet: (DropF) -> Void
    @State private var filter = StreetMapFilter.all
    @State private var snapshot = StreetRadarSnapshot()
    @State private var camera = MapCameraPosition.automatic
    @State private var visibleRect: MKMapRect?
    @State private var mapDistance: Double?
    @State private var hasInitialFocus = false
    @State private var showingList = false
    @State private var selection: RadarPin?
    @State private var loaded = false
    @State private var locating = false
    @State private var error: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.scenePhase) private var phase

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
        let spots = snapshot.spots(filter, in: store.spots)
        let position = store.location.fix?.position
        VStack(spacing: 0) {
            Group {
                if showingList {
                    locationList(spots)
                } else {
                    Map(position: $camera) {
                        ForEach(RadarPin.group(spots)) { pin in
                            let spot = pin.spot
                            let window = snapshot.piece(at: spot)?.windowStatus
                            Annotation(spot.title, coordinate: spot.radarCoordinate) {
                                Button { select(pin) } label: {
                                    DropBeaconAnnotation(spot: spot, window: window)
                                        .overlay(alignment: .topTrailing) {
                                            if pin.members.count > 1 {
                                                Text(pin.members.count.formatted()).font(.caption.bold())
                                                    .padding(4).background(Color.catalogSlate, in: .capsule)
                                            }
                                        }
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("\(spot.title)、\(spot.radarAppearance(window: window).label)")
                                .accessibilityValue(pin.members.count > 1 ? "\(pin.members.count) 件から選択" : "")
                                .accessibilityIdentifier("map.pin.\(spot.id)")
                            }
                            .annotationTitles(.hidden)
                        }
                    }
                    .mapStyle(.standard(elevation: .realistic, emphasis: .muted, pointsOfInterest: .excludingAll))
                    .mapControls { MapScaleView() }
                    .onMapCameraChange { context in
                        visibleRect = context.rect
                        mapDistance = context.camera.distance
                    }
                    .overlay {
                        if loaded && spots.isEmpty {
                            Label("該当する地点はありません", systemImage: "mappin.slash")
                                .font(.headline).padding(12).background(Color.catalogAsphalt, in: .rect(cornerRadius: 12))
                                .allowsHitTesting(false)
                        }
                    }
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
                if typeSize.isAccessibilitySize {
                    Text("\(spots.count) 地点").font(.caption.monospacedDigit())
                } else {
                    Label("\(spots.count) 地点", systemImage: "mappin.and.ellipse").monospacedDigit()
                }
                Spacer()
                Button {
                    showingList.toggle()
                } label: {
                    if typeSize.isAccessibilitySize {
                        Text(showingList ? "地図" : "一覧")
                    } else {
                        Label(showingList ? "地図に戻る" : "地点一覧", systemImage: showingList ? "map" : "list.bullet")
                    }
                }
                .buttonStyle(CatalogButtonStyle())
                .accessibilityLabel(showingList ? "地図に戻る" : "地点一覧")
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
        .onChange(of: store.spots.isEmpty, initial: true) {
            guard !hasInitialFocus, let city = RadarCity.tokyo.spot(in: store.spots) ?? store.spots.first else { return }
            hasInitialFocus = true
            focus(city.radarCoordinate)
        }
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
                    loaded = true
                    try await Task.sleep(for: .seconds(30))
                }
            } catch where !Task.isCancelled { self.error = "地点の開催状況を取得できませんでした。" }
            catch {}
        }
        .sheet(item: $selection) { selected in
            SpotDetailSheet(store: store, pin: selected, snapshot: snapshot, onOpenSpotInStreet: { spot in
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

    private func select(_ pin: RadarPin) {
        if let visibleRect, let mapDistance {
            let point = MKMapPoint(pin.spot.radarCoordinate)
            let center = MKMapPoint(x: point.x, y: point.y + visibleRect.height * 0.30)
            camera = .camera(MapCamera(centerCoordinate: center.coordinate, distance: mapDistance))
        }
        selection = pin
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
                    Button { selection = RadarPin(spot: spot, members: [spot]) } label: {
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
