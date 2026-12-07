import SwiftUI

@main
struct CentradoApp: App {
    @StateObject private var store = Store()
    @StateObject private var settings = AppSettings()

    var body: some Scene {
        WindowGroup {
            HomeView()
                .environmentObject(store)
                .environmentObject(settings)
                .tint(Theme.azul)
                .preferredColorScheme(.light)
        }
    }
}
