import SwiftUI

@main
struct SpotterApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var store = AppStore()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            Group {
                if store.data.onboarded {
                    if store.data.mode == .kid, store.data.screenCompanion {
                        ScreenCompanionRoot()
                    } else if store.data.mode == .kid {
                        KidRootView()
                    } else {
                        RootView()
                    }
                } else {
                    OnboardingView()
                }
            }
            .environmentObject(store)
            .tint(.orange)
            .task {
                // A workout in progress survives the app being closed: pick its Health session back up.
                ScreenSync.store = store
                if store.demoScreen == nil { WatchBridge.shared.activate(store: store) }
                if store.data.activeSession != nil, store.demoScreen == nil { await LiveWorkout.shared.recover() }
                await store.refreshHealth()
                await store.refreshKidDay()
                await store.syncFamily()
                await store.enablePush()
                await store.syncScreen()
                // A parent tapped a notification about a kid's request before the app was up.
                if ScreenParentModel.shared.wantsFamily, store.data.mode == .adult {
                    ScreenParentModel.shared.wantsFamily = false
                    store.showFamily = true
                }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await store.syncFamily() } }
            if phase != .active { store.saveNow() }
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var store: AppStore

    var body: some View {
        TabView(selection: $store.selectedTab) {
            TodayView()
                .tabItem { Label("Today", systemImage: "figure.strengthtraining.traditional") }
                .tag(0)
            ProgramView()
                .tabItem { Label("Program", systemImage: "list.bullet.clipboard") }
                .tag(1)
            FoodView()
                .tabItem { Label("Food", systemImage: "fork.knife") }
                .tag(2)
            ProgressScreen()
                .tabItem { Label("Progress", systemImage: "chart.line.uptrend.xyaxis") }
                .tag(3)
            CoachView()
                .tabItem { Label("Coach", systemImage: "bubble.left.and.text.bubble.right") }
                .tag(4)
        }
        .sheet(isPresented: $store.showFamily) {
            FamilyView(asSheet: true)
                .environmentObject(store)
                .tint(.orange)
        }
        .sheet(isPresented: $store.showEquipment) {
            EquipmentView()
                .environmentObject(store)
                .tint(.orange)
        }
        .fullScreenCover(isPresented: Binding(
            get: { store.data.activeSession != nil },
            set: { _ in })) {
            WorkoutView()
                .environmentObject(store)
                .tint(.orange)
        }
    }
}
