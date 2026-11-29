import SwiftUI

@main
struct SpendPaceApp: App {
    @StateObject private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .onChange(of: scenePhase) { _, phase in
                    switch phase {
                    case .active:
                        Task { await model.refresh() }
                    case .background:
                        // Dollar amounts never stay on screen once the app is left.
                        model.lock()
                    default:
                        break
                    }
                }
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        if model.isConnected {
            DashboardView()
        } else {
            SetupView()
        }
    }
}
