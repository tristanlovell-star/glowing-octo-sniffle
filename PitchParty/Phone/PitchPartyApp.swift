import SwiftUI

@main
struct PitchPartyApp: App {
    @StateObject private var model = PhoneModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            TabView {
                MicView()
                    .tabItem { Label("Mic", systemImage: "mic.fill") }
                SongsView()
                    .tabItem { Label("Charts", systemImage: "music.note.list") }
            }
            .environmentObject(model)
            .preferredColorScheme(.dark)
            .tint(.white)
            .task { model.resume() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                model.resume()
            } else if phase == .background {
                model.suspend()
            }
        }
    }
}
