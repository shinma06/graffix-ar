import Foundation
import MapKit
import Observation
import UIKit
import UserNotifications

struct PendingWorkDeletion: LocalizedError {
    var errorDescription: String? { "削除を完了できませんでした。次回の起動時に再開します" }
}

enum StreetMapFilter: CaseIterable, Hashable {
    case all, liveDrops, nightNeon, openWalls, mine

    var kinds: [SpotKindF] {
        switch self {
        case .all: [.liveDrop, .nightNeon, .legalWall, .myPieces]
        case .liveDrops: [.liveDrop]
        case .nightNeon: [.nightNeon]
        case .openWalls: [.legalWall]
        case .mine: [.myPieces]
        }
    }
}

struct StreetPiece: Sendable {
    let workId: WorkId
    let spot: SpotF?
    let freshness: WallFreshnessF
    let dropStatus: ClaimDecisionF?
    let windowStatus: ClaimDecisionF?
    let observedAtMs: UInt64
}

struct StreetSpotDetail {
    let spot: SpotF
    let creator: ProfileF
    let drop: WallDropF?
}

private struct StreetFeed: Sendable {
    var items: [FeedItemF] = []
    var next: WorkId?
    var followingTail: [FeedItemF] = []
    var tailCreators: Set<CreatorId>?
    var contentRevision: UInt64 = 0
    var revision: UInt64 = 0
}

private struct PieceReference: Sendable {
    let id: WorkId
    let spot: SpotF?
    let dropId: DropId?
}

private actor StreetThumbnails {
    private let images = NSCache<NSString, UIImage>()
    private var pending: [WorkId: Task<UIImage, any Error>] = [:]

    init() {
        images.countLimit = 48
        images.totalCostLimit = 24 * 1024 * 1024
    }

    func image(for id: WorkId, load: @escaping @Sendable () async throws -> SavedWork) async throws -> UIImage {
        if let cached = images.object(forKey: id as NSString) { return cached }
        if let task = pending[id] { return try await task.value }
        let task = Task {
            let work = try await load()
            try Task.checkCancellation()
            let raster = try work.renderScene(scene: .init(lighting: .dusk, material: CatalogWall.resolve(id).material, wallColor: nil),
                                              framing: .fitWork, width: 480, height: 270)
            guard let image = UIImage(raster: raster) else { throw CoreError.InvalidInput }
            images.setObject(image, forKey: id as NSString, cost: raster.rgba.count)
            return image
        }
        pending[id] = task
        defer { pending[id] = nil }
        return try await task.value
    }

    func invalidate(_ id: WorkId) {
        pending[id]?.cancel()
        images.removeObject(forKey: id as NSString)
    }
}

private actor StreetCatalog {
    let repository: StreetRepository
    let collector: CollectorId
    private let nowMs: @Sendable () -> UInt64
    private struct Cached<Value> {
        let value: Value
        let expires: ContinuousClock.Instant
    }
    private var freshness: [WorkId: Cached<WallFreshnessF>] = [:]
    private var decisions: [DropId: Cached<(personal: ClaimDecisionF, window: ClaimDecisionF)>] = [:]
    private var hadLocation = false
    private var feed = StreetFeed()

    init(repository: StreetRepository, collector: CollectorId, nowMs: @escaping @Sendable () -> UInt64) {
        self.repository = repository
        self.collector = collector
        self.nowMs = nowMs
    }

    func read<T: Sendable>(_ query: @Sendable (StreetRepository) throws -> T) rethrows -> T {
        try query(repository)
    }

    func clearLocationCache() { decisions.removeAll() }

    func deleteDraft(_ id: WorkId) throws {
        try repository.deleteDraft(workId: id)
        freshness[id] = nil
    }

    // 表示だけを最長2秒キャッシュ。獲得・通知は必ず新しい Rust の取引を実行する。
    func piece(_ ref: PieceReference, fix: LocationFixF?) throws -> StreetPiece {
        try piece(ref, fix: fix, now: nowMs(), instant: .now)
    }

    func pieces(_ refs: [PieceReference], limit: Int, includingFaded: Bool = false, fix: LocationFixF?) throws -> [StreetPiece] {
        let now = nowMs(), instant = ContinuousClock.now
        var result: [StreetPiece] = []
        for ref in refs {
            try Task.checkCancellation()
            guard result.count < limit else { break }
            let wall = try piece(ref, fix: fix, now: now, instant: instant)
            if includingFaded || wall.freshness.opacityBps > 0 { result.append(wall) }
        }
        return result
    }

    private func piece(_ ref: PieceReference, fix: LocationFixF?, now: UInt64,
                       instant: ContinuousClock.Instant) throws -> StreetPiece {
        let id = ref.id
        let state: WallFreshnessF
        if let hit = freshness[id], instant < hit.expires {
            state = hit.value
        } else {
            state = try repository.wallFreshness(workId: id, nowMs: now)
            freshness[id] = Cached(value: state, expires: instant + .seconds(2))
        }
        if hadLocation != (fix != nil) {
            clearLocationCache()
            hadLocation = fix != nil
        }
        let decision = try ref.dropId.map { drop in
            if let hit = decisions[drop], instant < hit.expires { return hit.value }
            let value = try repository.dropStatus(dropId: drop, collectorId: collector, nowMs: now, fix: fix)
            // 所持済み判定は会期より優先される。公開ビーコンは収集しない閲覧者で同じ時刻を照会する。
            let window = value == .alreadyClaimed
                ? try repository.dropStatus(dropId: drop, collectorId: "catalog-viewer", nowMs: now, fix: nil)
                : value
            let result = (personal: value, window: window)
            decisions[drop] = Cached(value: result, expires: instant + .seconds(2))
            return result
        }
        return StreetPiece(workId: id, spot: ref.spot, freshness: state,
                           dropStatus: decision?.personal, windowStatus: decision?.window, observedAtMs: now)
    }

    func claim(_ id: DropId, fix: LocationFixF?) throws -> ClaimReceiptF {
        let receipt = try repository.claimDrop(dropId: id, collectorId: collector, nowMs: nowMs(), fix: fix)
        decisions[id] = nil
        return receipt
    }

    func feed(after cursor: WorkId?) throws -> StreetFeed {
        if let cursor, cursor != feed.next { return feed }
        let page = try repository.feedForCollector(after: cursor, limit: 100, collectorId: collector)
        if cursor == nil { feed.items = page.items } else { feed.items += page.items }
        feed.next = page.next
        feed.followingTail = []
        feed.tailCreators = nil
        feed.contentRevision += 1
        feed.revision += 1
        return feed
    }

    func following(_ creators: Set<CreatorId>) throws -> StreetFeed {
        guard feed.tailCreators != creators else { return feed }
        var matches: [FeedItemF] = []
        var cursor = feed.next
        while let after = cursor, !creators.isEmpty {
            try Task.checkCancellation()
            let page = try repository.feedForCollector(after: after, limit: 100, collectorId: collector)
            matches += page.items.filter { creators.contains($0.creatorId) }
            cursor = page.next
        }
        feed.followingTail = matches
        feed.tailCreators = creators
        feed.revision += 1
        return feed
    }

    func react(_ id: WorkId, kind: ReactionKind) throws -> (ReactionF, StreetFeed) {
        let result = try repository.react(workId: id, collectorId: collector, kind: kind)
        freshness[id] = nil
        let summary = try repository.reactionSummary(workId: id, collectorId: collector)
        func update(_ items: inout [FeedItemF]) {
            guard let index = items.firstIndex(where: { $0.workId == id }) else { return }
            items[index].heartCount = summary.heartCount
            items[index].fireCount = summary.fireCount
            items[index].reactedHeart = summary.reactedHeart
            items[index].reactedFire = summary.reactedFire
        }
        update(&feed.items)
        update(&feed.followingTail)
        feed.contentRevision += 1
        feed.revision += 1
        return (result, feed)
    }

    func entered(_ id: DropId, fix: LocationFixF) throws -> Bool {
        try repository.notifyEntry(dropId: id, collectorId: collector, nowMs: nowMs(), fix: fix, subscribed: true)
    }

    func regions(center: GeoPointF, slots: UInt8) throws -> [DropRegion] {
        let cells = try Set(repository.nearbyCells(center: center, subscribed: true, availableSlots: slots))
        let spots = try repository.spots(filter: StreetMapFilter.all.kinds, center: center)
        return try spots.compactMap { spot in
            guard let id = spot.dropId, cells.contains(try proximityCell(point: spot.position)) else { return nil }
            let drop = try repository.dropDetails(id: id)
            return DropRegion(dropId: id, center: spot.position, radiusM: drop.radiusM)
        }
    }
}

/// Street、Spray、Map、Feed & Profile が共有する端末内の窓口。画面への反映だけを MainActor で行う。
@MainActor
@Observable
final class StreetAppStore {
    static let localCreatorID: CreatorId = "local"
    let works: LocalWorkStore
    let location: LocationDropAdapter
    let nowMs: @Sendable () -> UInt64
    let timelapse = TimelapseExportModel()
    private let catalog: StreetCatalog
    private let preferences: UserDefaults

    private var feed = StreetFeed()
    var globalFeed: [FeedItemF] { feed.items }
    var nextPage: WorkId? { feed.next }
    private(set) var spots: [SpotF] = []
    private(set) var locker: LockerF
    private(set) var followed: Set<CreatorId>
    private(set) var selectedSpot: StreetSpotDetail?
    private(set) var proximityError: (any Error)?
    @ObservationIgnored private var mapTask: Task<Void, Never>?
    @ObservationIgnored private var mapRequest = UUID()
    @ObservationIgnored private var selection = UUID()
    @ObservationIgnored private var subscription = UUID()
    @ObservationIgnored private var changingWorks = Set<WorkId>()
    var followingFeed: [FeedItemF] { (feed.items + feed.followingTail).filter { followed.contains($0.creatorId) } }
    var followingIsComplete: Bool { nextPage == nil || followed.isEmpty || feed.tailCreators == followed }
    var feedContentRevision: UInt64 { feed.contentRevision }
    private let thumbnails = StreetThumbnails()

    private init(repository: StreetRepository, works: LocalWorkStore, location: LocationDropAdapter,
                 preferences: UserDefaults, nowMs: @escaping @Sendable () -> UInt64) {
        let collector: CollectorId = "local"
        catalog = StreetCatalog(repository: repository, collector: collector, nowMs: nowMs)
        locker = LockerF(collectorId: collector, items: [])
        self.works = works
        self.location = location
        self.nowMs = nowMs
        self.preferences = preferences
        followed = Set(preferences.stringArray(forKey: "street.following") ?? [])
    }

    @concurrent private static func repository(store: any StreetStore, links: [CatalogLinkF]) async throws -> StreetRepository {
        try StreetRepository.withCatalogLinks(store: store, links: links)
    }

    static func open(works: LocalWorkStore? = nil, links: [CatalogLinkF] = []) async throws -> StreetAppStore {
        let repository = try await repository(store: LocalStreetStore(), links: links)
        let drafts = if let works { works } else { await LocalWorkStore.open() }
        let store = StreetAppStore(repository: repository, works: drafts, location: LocationDropAdapter(),
                                   preferences: .standard, nowMs: { UInt64(Date.now.timeIntervalSince1970 * 1000) })
        try await store.load()
        return store
    }

    #if DEBUG && targetEnvironment(simulator)
    private(set) var isSimulation = false

    /// 位置・時計を注入する場合は、作品、収集記録、フォロー、購読設定も専用領域に分ける。
    static func openSimulation(name: UUID, nowMs: (@Sendable () -> UInt64)? = nil,
                               links: [CatalogLinkF] = [], works: LocalWorkStore? = nil,
                               storage: (any StreetStore)? = nil) async throws -> StreetAppStore {
        let directory = URL.applicationSupportDirectory.appending(path: "StreetSimulation").appending(path: name.uuidString)
        guard let defaults = UserDefaults(suiteName: "Graffix.StreetSimulation." + name.uuidString) else {
            throw CoreError.Conflict
        }
        let repo = try await repository(store: storage ?? LocalStreetStore(directory: directory), links: links)
        let clock: @Sendable () -> UInt64
        if let nowMs {
            clock = nowMs
        } else {
            let opening = try await showcaseOpening(in: repo)
            clock = { opening }
        }
        let drafts = if let works { works } else { await LocalWorkStore.open(directory: directory.appending(path: "works")) }
        let store = StreetAppStore(repository: repo, works: drafts,
                                   location: .simulation(), preferences: defaults, nowMs: clock)
        store.isSimulation = true
        try await store.load()
        return store
    }

    @concurrent private static func showcaseOpening(in repository: StreetRepository) async throws -> UInt64 {
        let spots = try repository.spots(filter: StreetMapFilter.all.kinds, center: nil)
        let starts = try spots.compactMap(\.dropId).map { try repository.dropDetails(id: $0).startMs }
        guard let opening = starts.max() else { throw CoreError.InvalidInput }
        return opening
    }

    func teleport(to spotId: SpotId) async throws {
        let spot = try await catalog.read { try $0.spot(id: spotId) }
        try location.teleport(to: spot)
        await catalog.clearLocationCache()
        try await refreshMap()
    }
    #endif

    private func load() async throws {
        for id in works.pendingDeletions {
            // 失敗した原稿のマーカーは残し、他の削除とカタログの読込を続ける。
            try? await completeDeletion(id)
        }
        location.onLocationChange = { [weak self] in
            guard let self else { return }
            self.mapTask?.cancel()
            self.mapTask = Task { [weak self] in
                do { try await self?.refreshMap() }
                catch where !Task.isCancelled { self?.proximityError = error }
                catch {}
            }
        }
        location.onEntry = { [weak self] id, fix in
            Task { [weak self] in await self?.handleEntry(id, fix: fix) }
        }
        location.setSubscription(preferences.bool(forKey: "street.proximity"))
        try await refresh()
    }

    func refresh() async throws {
        publishFeed(try await catalog.feed(after: nil))
        try await refreshMap()
        try await refreshLocker()
    }

    func loadMoreFeed() async throws {
        guard let cursor = nextPage else { return }
        publishFeed(try await catalog.feed(after: cursor))
    }

    /// Map から直接開いた作品も通常の Feed と同じ反応状態を参照する。
    func resolveFeedItem(_ id: WorkId) async throws -> FeedItemF {
        while true {
            if let item = globalFeed.first(where: { $0.workId == id }) { return item }
            guard nextPage != nil else { throw CoreError.InvalidInput }
            try Task.checkCancellation()
            try await loadMoreFeed()
        }
    }

    func loadFollowingFeed() async throws {
        publishFeed(try await catalog.following(followed))
    }

    private func publishFeed(_ update: StreetFeed) {
        if update.revision > feed.revision { feed = update }
    }

    func alignment(for id: WorkId) -> StreetAlignment {
        guard let values = preferences.array(forKey: "street.alignment." + id) as? [Int], values.count == 3 else {
            return StreetAlignment()
        }
        return StreetAlignment(horizontal: Double(values[0]) / 1000, vertical: Double(values[1]) / 1000,
                               degrees: Double(values[2]) / 100)
    }

    func confirm(_ alignment: StreetAlignment, for id: WorkId) {
        preferences.set([Int((alignment.horizontal * 1000).rounded()), Int((alignment.vertical * 1000).rounded()),
                         Int((alignment.degrees * 100).rounded())], forKey: "street.alignment." + id)
    }

    func setFollowing(_ creator: CreatorId, enabled: Bool) {
        if enabled { followed.insert(creator) } else { followed.remove(creator) }
        preferences.set(followed.sorted(), forKey: "street.following")
    }

    func profile(id: CreatorId) async throws -> ProfileF {
        try await catalog.read { try $0.profile(id: id) }
    }

    func drop(id: DropId) async throws -> WallDropF {
        try await catalog.read { try $0.dropDetails(id: id) }
    }

    /// 作者のギャラリーや DROP は、画面で読み込んだ Feed のページに限らず参照できる。
    func publishedItems(ids: Set<WorkId>) async throws -> [FeedItemF] {
        let loaded = globalFeed.filter { ids.contains($0.workId) }
        guard loaded.count < ids.count, nextPage != nil else { return loaded }
        let collector = catalog.collector
        return try await catalog.read { repository in
            var items: [FeedItemF] = []
            var cursor: WorkId?
            repeat {
                try Task.checkCancellation()
                let page = try repository.feedForCollector(after: cursor, limit: 100, collectorId: collector)
                items += page.items.filter { ids.contains($0.workId) }
                cursor = page.next
            } while cursor != nil && items.count < ids.count
            return items
        }
    }

    func mapSpots(_ filter: StreetMapFilter) -> [SpotF] {
        spots.filter { filter.kinds.contains($0.kind) }
    }

    private func refreshMap() async throws {
        let request = UUID()
        mapRequest = request
        let center = location.fix?.position
        let sorted = try await catalog.read { try $0.spots(filter: StreetMapFilter.all.kinds, center: center) }
        try Task.checkCancellation()
        guard mapRequest == request, center == location.fix?.position else { return }
        spots = sorted
        if let id = selectedSpot?.spot.id, !spots.contains(where: { $0.id == id }) {
            selection = UUID()
            selectedSpot = nil
        }
        if location.subscribed, let center {
            let regions = try await catalog.regions(center: center, slots: location.availableSlots)
            try Task.checkCancellation()
            guard mapRequest == request, center == location.fix?.position else { return }
            location.replaceRegions(regions)
        }
    }

    func selectSpot(_ id: SpotId?) async throws {
        let request = UUID()
        selection = request
        guard let id else { selectedSpot = nil; return }
        let detail = try await catalog.read { repository in
            let spot = try repository.spot(id: id)
            return StreetSpotDetail(spot: spot, creator: try repository.profile(id: spot.creatorId),
                                    drop: try spot.dropId.map { try repository.dropDetails(id: $0) })
        }
        if selection == request { selectedSpot = spots.contains { $0.id == id } ? detail : nil }
    }

    func openWalkingRoute(to spot: SpotF) -> Bool {
        let item = MKMapItem(location: CLLocation(latitude: spot.position.lat, longitude: spot.position.lon), address: nil)
        item.name = spot.title
        return item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeWalking])
    }

    private func reference(_ workId: WorkId, at knownSpot: SpotF? = nil) -> PieceReference {
        let spot = knownSpot ?? spots.first { $0.workId == workId }
        let drop = spot?.dropId ?? globalFeed.first { $0.workId == workId }?.dropId
        return PieceReference(id: workId, spot: spot, dropId: drop)
    }

    func piece(workId: WorkId) async throws -> StreetPiece {
        try await catalog.piece(reference(workId), fix: location.fix)
    }

    func nearbyPieces(limit: Int = 20, includingFaded: Bool = false) async throws -> [StreetPiece] {
        let refs = spots.compactMap { spot in
            spot.workId.map { reference($0, at: spot) }
        }
        return try await catalog.pieces(refs, limit: limit, includingFaded: includingFaded, fix: location.fix)
    }

    func featuredPieces(limit: Int = 20, includingFaded: Bool = false, items: [FeedItemF]? = nil) async throws -> [StreetPiece] {
        let places = Dictionary(spots.compactMap { spot in spot.workId.map { ($0, spot) } },
                                uniquingKeysWith: { first, _ in first })
        let refs = (items ?? globalFeed).map { item in
            PieceReference(id: item.workId, spot: places[item.workId], dropId: item.dropId ?? places[item.workId]?.dropId)
        }
        return try await catalog.pieces(refs, limit: limit, includingFaded: includingFaded, fix: location.fix)
    }

    func claimDrop(dropId: DropId) async throws -> ClaimReceiptF {
        try await claimDrop(dropId: dropId, location: location.observation)
    }

    func claimDrop(dropId: DropId, location sample: LocationDropAdapter.Sample?) async throws -> ClaimReceiptF {
        let receipt = try await catalog.claim(dropId, fix: location.fix(for: sample))
        try await refreshLocker()
        return receipt
    }

    func react(workId: WorkId, kind: ReactionKind) async throws -> ReactionF {
        let (reaction, update) = try await catalog.react(workId, kind: kind)
        publishFeed(update)
        return reaction
    }

    private func refreshLocker() async throws {
        let id = catalog.collector
        locker = try await catalog.read { try $0.locker(id: id) }
    }

    func equip(_ rewardId: RewardId, loading: (RewardF) async throws -> Void) async throws {
        guard let item = locker.items.first(where: { $0.reward.id == rewardId }) else { throw CoreError.NotEntitled }
        try Task.checkCancellation()
        try await loading(item.reward)
        _ = try await equip(rewardId)
    }

    func equip(_ rewardId: RewardId) async throws -> RewardF {
        let id = catalog.collector
        let reward = try await catalog.read { try $0.equip(collectorId: id, rewardId: rewardId) }
        try await refreshLocker()
        return reward
    }

    @discardableResult
    func saveDraft(bytes: Data, title: String) throws -> LocalWorkRecord {
        try works.save(canvasBytes: bytes, title: title, coordinate: nil)
    }

    func savedWork(id: WorkId) async throws -> SavedWork {
        if let draft = works.works.first(where: { $0.id == id }) {
            return try await works.decodedCanvas(for: draft).work
        }
        return try await catalog.read { try SavedWork(bytes: $0.showcaseCanvas(workId: id)) }
    }

    func thumbnail(id: WorkId) async throws -> UIImage {
        try await thumbnails.image(for: id) { try await self.savedWork(id: id) }
    }

    func publish(_ draft: LocalWorkRecord, at spotId: SpotId?) async throws {
        guard changingWorks.insert(draft.id).inserted else { throw CoreError.Conflict }
        defer { changingWorks.remove(draft.id) }
        let bytes = try works.canvas(for: draft).bytes
        // 原稿・旧作品の取込を先に完了する。公開索引の失敗は同じ WorkId で再試行できる。
        try await catalog.read {
            try $0.registerDraft(workId: draft.id, bytes: bytes)
            try $0.publish(workId: draft.id, spotId: spotId)
        }
        try await refresh()
    }

    func unpublish(_ id: WorkId) async throws {
        guard changingWorks.insert(id).inserted else { throw CoreError.Conflict }
        defer { changingWorks.remove(id) }
        try await catalog.read { try $0.unpublish(workId: id) }
        try await refresh()
    }

    func deleteWork(id: WorkId) async throws {
        guard changingWorks.insert(id).inserted else { throw CoreError.Conflict }
        defer { changingWorks.remove(id) }
        guard let draft = works.works.first(where: { $0.id == id }) else { throw CoreError.InvalidInput }
        try works.beginDeletion(draft)
        do { try await completeDeletion(id) }
        catch { throw PendingWorkDeletion() }
        publishFeed(try await catalog.feed(after: nil))
        try await refreshMap()
    }

    private func completeDeletion(_ id: WorkId) async throws {
        let creator = Self.localCreatorID
        try await catalog.read { repository in
            if try repository.profile(id: creator).works.contains(id) {
                try repository.unpublish(workId: id)
            }
        }
        try works.deleteFiles(for: id)
        try await catalog.deleteDraft(id)
        await thumbnails.invalidate(id)
        preferences.removeObject(forKey: "street.alignment." + id)
        try works.finishDeletion(id)
    }

    func exportTimelapse(workId: WorkId, scene: SceneConfigF, speed: Float) async throws {
        let work = try await savedWork(id: workId)
        try Task.checkCancellation()
        timelapse.start(work.timelapseExport(request: defaultTimelapseExportRequest(speed: speed), scene: scene))
    }

    func openMusicLink(dropId: DropId,
                       using openURL: (URL) async -> Bool = { await UIApplication.shared.open($0) }) async throws -> Bool {
        let link = try await drop(id: dropId).musicLink
        try Task.checkCancellation()
        return await open(link, using: openURL)
    }

    func openProfileLink(creatorId: CreatorId, kind: UInt8,
                         using openURL: (URL) async -> Bool = { await UIApplication.shared.open($0) }) async throws -> Bool {
        let creator = try await profile(id: creatorId)
        try Task.checkCancellation()
        return await open(creator.verifiedLinks.first { $0.kind == kind }, using: openURL)
    }

    private func open(_ link: VerifiedLinkF?, using openURL: (URL) async -> Bool) async -> Bool {
        guard let link, let url = URL(string: link.url) else { return false }
        return await openURL(url)
    }

    func setProximityAlerts(_ enabled: Bool) async throws {
        let request = UUID()
        subscription = request
        let center = UNUserNotificationCenter.current()
        let granted = enabled ? try await center.requestAuthorization(options: [.alert]) : false
        guard subscription == request else { return }
        preferences.set(granted, forKey: "street.proximity")
        location.setSubscription(granted, requestBackgroundAccess: granted)
        try await refreshMap()
    }

    private func handleEntry(_ id: DropId, fix: LocationFixF) async {
        do {
            guard location.subscribed, location.fix != nil,
                  try await catalog.entered(id, fix: fix), location.subscribed, location.fix != nil else { return }
            let message = UNMutableNotificationContent()
            message.title = "近くの WALL DROP"
            message.body = spots.first(where: { $0.dropId == id })?.title ?? "Street で作品を開けます。"
            try await UNUserNotificationCenter.current().add(
                UNNotificationRequest(identifier: "Graffix.Drop." + id, content: message, trigger: nil))
        } catch {
            proximityError = error
        }
    }
}
