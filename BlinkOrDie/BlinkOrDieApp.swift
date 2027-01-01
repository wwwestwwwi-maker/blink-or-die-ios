import SwiftUI

@main
struct BlinkOrDieApp: App {
    @StateObject private var settings = Settings()
    @StateObject private var store = Store()
    @StateObject private var tracker = FaceTracker()

    var body: some Scene {
        WindowGroup {
            HomeView(settings: settings, store: store, tracker: tracker)
        }
    }
}
