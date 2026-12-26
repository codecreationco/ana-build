import SwiftUI

@main
struct MasareefApp: App {
    @StateObject private var store = Store()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            HomeScreen()
                .environmentObject(store)
                .environment(\.layoutDirection, .rightToLeft)
                .environment(\.locale, Locale(identifier: "ar@numbers=latn"))
                .onChange(of: phase, initial: true) { _, p in if p == .active { Task { await store.refresh() } } }
                .onReceive(NotificationCenter.default.publisher(for: MessageQueue.changed)) { _ in Task { await store.refresh() } }
        }
    }
}
