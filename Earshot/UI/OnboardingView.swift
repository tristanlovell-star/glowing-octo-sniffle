import AVFoundation
import SwiftUI
import UserNotifications

/// First run: says plainly what the app does and asks for the permissions it needs.
struct OnboardingView: View {
    @EnvironmentObject private var model: AppModel
    @State private var micAllowed = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Image(systemName: "ear.badge.waveform")
                    .font(.system(size: 52, weight: .semibold))
                    .foregroundStyle(Color.accent)
                    .padding(.top, 30)
                Text("Earshot keeps track of what you agree to").font(.largeTitle.weight(.bold))
                Text("It listens through the day, notes the commitments, actions, decisions and context from your conversations, and emails you one pack each evening.")
                    .font(.title3).foregroundStyle(.secondary)

                point("waveform", "Records only when someone speaks", "Silence is never recorded, which is what makes all-day listening easy on the battery.")
                point("iphone", "Transcribed on your iPhone", "Audio never leaves the phone and is deleted once it's transcribed. Only text goes to Claude to write the notes.")
                point("book", "Learns your world", "It remembers the people, projects and jargon it hears, and you can correct or add to what it knows.")
                point("person.2", "Tell people", "Recording others can be restricted by law and workplace rules. Let people know, and pause it when you should.")

                Button {
                    Task {
                        micAllowed = await AVAudioApplication.requestRecordPermission()
                        _ = await Transcriber.speechAllowed()
                        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
                        if await !CalendarContext.requestAccess() { model.settings.useCalendar = false }
                        model.settings.onboarded = true
                        if micAllowed { model.startListening() }
                    }
                } label: {
                    Text("Allow access and start").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .padding(.top, 6)
                Text("You'll be asked for the microphone, speech recognition (it stays on this iPhone), notifications (to tell you the pack was sent) and your calendar (to label conversations with the meeting they were in).")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .padding(24)
        }
    }

    private func point(_ symbol: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol).font(.title3).foregroundStyle(Color.accent).frame(width: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }
}
