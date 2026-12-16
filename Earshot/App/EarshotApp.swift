import BackgroundTasks
import SwiftUI

@main
struct EarshotApp: App {
    @StateObject private var model = AppModel.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            Group {
                if model.settings.onboarded && model.demoScreen != "onboarding" {
                    RootView()
                } else {
                    OnboardingView()
                }
            }
            .environmentObject(model)
            .tint(Color.accent)
            .task { await model.launch() }
        }
        .onChange(of: scenePhase) { _, phase in
            model.isForeground = phase == .active
            if phase == .active {
                model.engine.recover()
                Task {
                    await model.packIfDue()
                    if model.shouldProcessNow { await model.processPending() }
                }
            } else if phase == .background {
                model.scheduleBackgroundWake()
            }
        }
        // iOS wakes the app around the day pack time if it isn't already running.
        .backgroundTask(.appRefresh(AppModel.packTask)) {
            await AppModel.shared.packIfDue()
            await AppModel.shared.scheduleBackgroundWake()
        }
    }
}

extension Color {
    static let accent = Color(red: 0.11, green: 0.45, blue: 0.56)
}

struct RootView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        TabView(selection: $model.selectedTab) {
            TodayView()
                .tabItem { Label("Today", systemImage: "ear") }
                .tag(0)
            HistoryView()
                .tabItem { Label("Days", systemImage: "calendar") }
                .tag(1)
            ContextView()
                .tabItem { Label("Context", systemImage: "book") }
                .tag(2)
            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape") }
                .tag(3)
        }
    }
}
