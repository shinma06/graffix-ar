import CoreLocation
import Foundation
import Observation

struct DropRegion: Equatable, Sendable {
    let dropId: DropId
    let center: GeoPointF
    let radiusM: UInt32
}

/// 明示的な位置取得・購読だけを OS に渡す。測位履歴は保存しない。
@MainActor
@Observable
final class LocationDropAdapter: NSObject, CLLocationManagerDelegate {
    /// 測位の出所と受信時点を保ったまま、Map から Street の確認画面に引き継げる。
    struct Sample: Sendable {
        fileprivate let source: UUID
        fileprivate let receivedAt: ContinuousClock.Instant
        fileprivate let measurement: LocationFixF
    }

    private static let prefix = "Graffix.Drop."
    @ObservationIgnored private let manager: CLLocationManager?
    private var source = UUID()
    private(set) var observation: Sample?
    private(set) var subscribed = false
    private(set) var authorization: CLAuthorizationStatus = .notDetermined
    private(set) var error: (any Error)?
    private var regions: [DropRegion] = []
    private var pendingEntries = Set<DropId>()
    @ObservationIgnored var onLocationChange: (() -> Void)?
    @ObservationIgnored var onEntry: ((DropId, LocationFixF) -> Void)?

    override convenience init() {
        self.init(manager: CLLocationManager())
    }

    private init(manager: CLLocationManager?) {
        self.manager = manager
        super.init()
        authorization = manager?.authorizationStatus ?? .authorizedWhenInUse
        manager?.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
        manager?.delegate = self
    }

    var fix: LocationFixF? { fix(for: observation) }

    func fix(for observation: Sample?) -> LocationFixF? {
        guard isAuthorized, let observation, observation.source == source else { return nil }
        var fix = observation.measurement
        let ms = max(0, observation.receivedAt.duration(to: .now).secondsValue * 1000)
        let (age, overflow) = fix.monotonicAgeMs.addingReportingOverflow(UInt64(ms))
        fix.monotonicAgeMs = overflow ? .max : age
        return fix
    }

    private var isAuthorized: Bool {
        switch manager?.authorizationStatus ?? authorization {
        case .authorizedWhenInUse, .authorizedAlways: true
        default: false
        }
    }

    var availableSlots: UInt8 {
        let others = manager?.monitoredRegions.filter { !$0.identifier.hasPrefix(Self.prefix) }.count ?? 0
        return UInt8(max(0, 20 - others))
    }

    func requestLocation() {
        error = nil
        guard let manager else { return }
        if isAuthorized { manager.requestLocation() }
        else if manager.authorizationStatus == .notDetermined {
            waitingForPermission = true
            manager.requestWhenInUseAuthorization()
        }
    }

    func setSubscription(_ enabled: Bool, requestBackgroundAccess: Bool = false) {
        subscribed = enabled
        if enabled {
            if requestBackgroundAccess, let manager,
               manager.authorizationStatus == .notDetermined || manager.authorizationStatus == .authorizedWhenInUse {
                waitingForPermission = true
                manager.requestAlwaysAuthorization()
                if isAuthorized { manager.requestLocation() }
            } else {
                requestLocation()
            }
        } else {
            waitingForPermission = false
            pendingEntries.removeAll()
            replaceRegions([])
        }
    }

    func replaceRegions(_ requested: [DropRegion]) {
        regions = subscribed && isAuthorized ? Array(requested.prefix(Int(availableSlots))) : []
        guard let manager else { return }
        let existing = manager.monitoredRegions.filter { $0.identifier.hasPrefix(Self.prefix) }
        let ids = Set(regions.map { Self.prefix + $0.dropId })
        for region in existing where !ids.contains(region.identifier) {
            manager.stopMonitoring(for: region)
        }
        guard CLLocationManager.isMonitoringAvailable(for: CLCircularRegion.self) else { return }
        for region in regions {
            let id = Self.prefix + region.dropId
            let radius = min(Double(region.radiusM), manager.maximumRegionMonitoringDistance)
            guard radius > 0 else { continue }
            let center = CLLocationCoordinate2D(latitude: region.center.lat, longitude: region.center.lon)
            if let old = existing.first(where: { $0.identifier == id }) as? CLCircularRegion,
               old.radius == radius, old.center.latitude == center.latitude, old.center.longitude == center.longitude {
                continue
            }
            let circle = CLCircularRegion(center: center, radius: radius, identifier: id)
            circle.notifyOnExit = false
            manager.startMonitoring(for: circle)
        }
    }

    private func authorizationChanged() {
        guard let manager else { return }
        authorization = manager.authorizationStatus
        if isAuthorized {
            if subscribed || waitingForPermission { manager.requestLocation() }
        } else {
            source = UUID()
            observation = nil
            pendingEntries.removeAll()
            replaceRegions([])
        }
        if authorization != .notDetermined { waitingForPermission = false }
        onLocationChange?()
    }

    private var waitingForPermission = false

    private func observe(_ location: CLLocation) {
        guard isAuthorized else { return }
        // 最初のコールバックに過去の測位が含まれる場合も、以後の経過は単調時計で測る。
        let age = Date().timeIntervalSince(location.timestamp) * 1000
        let ageMs = age.isFinite && age >= 0 && age < Double(UInt64.max) ? UInt64(age.rounded(.up)) : .max
        let sample = LocationFixF(position: GeoPointF(lat: location.coordinate.latitude, lon: location.coordinate.longitude),
                                  authorized: true, monotonicAgeMs: ageMs, horizontalAccuracyM: location.horizontalAccuracy)
        observation = Sample(source: source, receivedAt: .now, measurement: sample)
        onLocationChange?()
        if subscribed, let fix {
            for id in pendingEntries { onEntry?(id, fix) }
        }
        pendingEntries.removeAll()
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in self.authorizationChanged() }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let last = locations.last else { return }
        Task { @MainActor in self.observe(last) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didEnterRegion region: CLRegion) {
        let identifier = region.identifier
        Task { @MainActor in
            guard self.subscribed, self.isAuthorized, identifier.hasPrefix(Self.prefix) else { return }
            let id = String(identifier.dropFirst(Self.prefix.count))
            // 再起動直後にも OS が以前の登録への進入を配信する。
            guard self.regions.contains(where: { $0.dropId == id })
                    || self.manager?.monitoredRegions.contains(where: { $0.identifier == identifier }) == true else { return }
            self.pendingEntries.insert(id)
            self.requestLocation()
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {
        Task { @MainActor in
            self.error = error
            self.pendingEntries.removeAll()
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, monitoringDidFailFor region: CLRegion?, withError error: any Error) {
        Task { @MainActor in self.error = error }
    }

    #if DEBUG && targetEnvironment(simulator)
    static func simulation() -> LocationDropAdapter { LocationDropAdapter(manager: nil) }

    func teleport(to spot: SpotF) throws {
        guard manager == nil else { throw CoreError.InvalidInput }
        if subscribed, let id = spot.dropId, regions.contains(where: { $0.dropId == id }) { pendingEntries.insert(id) }
        observe(CLLocation(coordinate: CLLocationCoordinate2D(latitude: spot.position.lat, longitude: spot.position.lon),
                           altitude: 0, horizontalAccuracy: 1, verticalAccuracy: -1, timestamp: Date()))
    }
    #endif
}
