import SwiftUI

@main
struct SwipeCleanApp: App {
    @StateObject private var library = LibraryModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView(library: library)
                .task { library.refreshAuthorization() }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active { library.refreshAuthorization() }
                    if phase == .background { library.flushWrites() }
                }
        }
    }
}
