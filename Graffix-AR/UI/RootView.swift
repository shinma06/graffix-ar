import SwiftUI

struct StreetTarget: Equatable {
    let workId: WorkId
    let openDropSheet: Bool
    var startReplay = false
}

@MainActor @Observable
final class StreetNavigation {
    enum Tab: Int { case street, spray, map, feed }
    var tab = Tab.street
    var streetTarget: StreetTarget? {
        didSet { if streetTarget != nil { tab = .street } }
    }
    let studio = SprayStudio()

    func openInSpray(wallStyle: StreetWallStyle, reward: RewardF?) async throws {
        if let reward { try await studio.equip(reward) }
        studio.virtual.can.material = wallStyle.material
        studio.light = wallStyle.light
        tab = .spray
    }
}

struct RootView: View {
    @State private var appStore: StreetAppStore?
    @State private var navigation = StreetNavigation()
    @State private var message: String?
    @State private var attempt = 0
    @State private var restoreError: String?

    var body: some View {
        Group {
            if let appStore {
                StreetTabs(store: appStore, navigation: navigation, selection: navigation.tab)
                    .ignoresSafeArea()
            } else if let message {
                ContentUnavailableView {
                    Label("作品を読み込めませんでした", systemImage: "square.stack.3d.up.slash")
                } description: { Text(message) } actions: {
                    Button("再読み込み") { attempt += 1 }.buttonStyle(StreetControlStyle(tint: StreetTheme.cyan))
                }
            } else {
                ProgressView("壁を読み込み中").tint(StreetTheme.cyan)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(StreetTheme.background)
        .task(id: attempt) {
            guard appStore == nil else { return }
            message = nil
            do {
                let opened: StreetAppStore
                #if DEBUG && targetEnvironment(simulator)
                let process = ProcessInfo.processInfo
                let seeded = process.arguments.contains(UITestWorkFixtures.launchArgument)
                if seeded || process.arguments.contains("-GraffixStreetUITest") {
                    let name = process.environment["GRAFFIX_SIMULATION"].flatMap(UUID.init(uuidString:)) ?? UUID()
                    opened = try await StreetAppStore.openSimulation(name: name, works: seeded ? await LocalWorkStore.open() : nil)
                } else {
                    let name = UUID(uuidString: "5E942233-E171-402C-AC49-7968260E846E")!
                    opened = try await StreetAppStore.openSimulation(name: name, nowMs: { UInt64(Date().timeIntervalSince1970 * 1000) })
                }
                #else
                opened = try await StreetAppStore.open()
                #endif
                appStore = opened
                if !opened.works.pendingDeletions.isEmpty { restoreError = PendingWorkDeletion().streetMessage }
                do { try await navigation.studio.restore(from: opened.locker) }
                catch { restoreError = [restoreError, error.streetMessage].compactMap { $0 }.joined(separator: "\n") }
            } catch { message = error.streetMessage }
        }
        .streetError($restoreError)
    }
}

/// 標準のフローティングタブに独立した ID と日本語の読み上げ名を設定する。
private struct StreetTabs: UIViewControllerRepresentable {
    let store: StreetAppStore
    let navigation: StreetNavigation
    let selection: StreetNavigation.Tab

    func makeCoordinator() -> Coordinator { Coordinator(navigation) }

    func makeUIViewController(context: Context) -> UITabBarController {
        let tabs = UITabBarController()
        tabs.overrideUserInterfaceStyle = .dark
        tabs.tabBar.tintColor = UIColor(StreetTheme.cyan)
        tabs.tabBar.unselectedItemTintColor = UIColor(StreetTheme.chrome)
        tabs.delegate = context.coordinator
        let route = navigation
        let street = StreetScreen(store: store, navigation: route, camera: route.studio.camera, openInSpray: route.openInSpray)
        let spray = SprayScreen(store: store, studio: route.studio)
        let map = StreetMapScreen(store: store, onOpenSpotInStreet: { spot in
            if let id = spot.workId { route.streetTarget = StreetTarget(workId: id, openDropSheet: false) }
        }, onOpenDropInStreet: { drop in
            route.streetTarget = StreetTarget(workId: drop.workId, openDropSheet: true)
        })
        let feed = FeedProfileScreen(store: store, onOpenWorkInStreet: { item in
            route.streetTarget = StreetTarget(workId: item.workId, openDropSheet: false, startReplay: true)
        }, onOpenDropInStreet: { item in
            route.streetTarget = StreetTarget(workId: item.workId, openDropSheet: true)
        }, onEquipAndSpray: { reward in
            let source = store.locker.items.first { $0.reward.id == reward.id }?.source
            let spot = store.spots.first { source != nil && $0.dropId == source }
            let material = CatalogWall.resolve(spot?.workId ?? "", spot: spot).material
            try await route.openInSpray(wallStyle: StreetWallStyle(material: material, light: route.studio.light), reward: reward)
        })

        func host(_ view: some View, _ title: String, _ label: String, _ symbol: String,
                  _ tab: StreetNavigation.Tab) -> UIViewController {
            let host = UIHostingController(rootView: view.preferredColorScheme(.dark).tint(StreetTheme.cyan))
            host.view.backgroundColor = UIColor(StreetTheme.background)
            let icon = tab == .spray ? SprayCanGlyph.tabIcon() : UIImage(systemName: symbol)
            host.tabBarItem = UITabBarItem(title: title, image: icon, tag: tab.rawValue)
            host.tabBarItem.accessibilityLabel = label
            host.tabBarItem.accessibilityIdentifier = "tab." + String(describing: tab)
            return host
        }
        tabs.viewControllers = [
            host(street, "Street", "ストリート", "viewfinder", .street),
            host(spray, "Spray", "スプレー", "paintbrush.pointed.fill", .spray),
            host(map, "Map", "マップ", "map.fill", .map),
            host(feed, "Feed", "フィードとプロフィール", "rectangle.stack.fill", .feed)
        ]
        return tabs
    }

    func updateUIViewController(_ tabs: UITabBarController, context: Context) {
        if tabs.selectedIndex != selection.rawValue { tabs.selectedIndex = selection.rawValue }
    }

    final class Coordinator: NSObject, UITabBarControllerDelegate {
        let navigation: StreetNavigation
        init(_ navigation: StreetNavigation) { self.navigation = navigation }
        func tabBarController(_ tabBarController: UITabBarController, didSelect viewController: UIViewController) {
            if let tab = StreetNavigation.Tab(rawValue: viewController.tabBarItem.tag) { navigation.tab = tab }
        }
    }
}
