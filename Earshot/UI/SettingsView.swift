import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @State private var claudeKey = ""
    @State private var mailKey = ""
    @State private var hasClaudeKey = Keychain.claudeKey != nil
    @State private var hasMailKey = Keychain.mailKey != nil
    @State private var testResult: String?
    @State private var testing = false
    @State private var calendarLink = ""
    @State private var hasCalendarLink = Keychain.calendarLink != nil
    @State private var calendarResult: String?
    @State private var checkingCalendar = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField(hasClaudeKey ? "Key saved. Paste a new one to replace it." : "Paste your Claude API key", text: $claudeKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onSubmit(saveKeys)
                    if !claudeKey.isEmpty { Button("Save key", action: saveKeys) }
                } header: {
                    Text("Notes (Claude)")
                } footer: {
                    Text("Conversations are transcribed on this iPhone. Only the text, your context book and nearby calendar entries are sent to Claude to write the notes, using your own key from console.anthropic.com. It's kept in the iPhone Keychain.")
                }

                Section {
                    TextField("Send the day pack to", text: $model.settings.recipient)
                        .keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
                    DatePicker("Send at", selection: packTime, displayedComponents: .hourAndMinute)
                    Picker("Email service", selection: $model.settings.mailProvider) {
                        ForEach(Settings.MailProvider.allCases) { Text($0.title).tag($0) }
                    }
                    SecureField(hasMailKey ? "Key saved. Paste a new one to replace it." : "Paste the \(model.settings.mailProvider.title) API key", text: $mailKey)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .onSubmit(saveKeys)
                    if !mailKey.isEmpty { Button("Save key", action: saveKeys) }
                    TextField(model.settings.mailProvider == .resend ? "From address" : "Inbox address, e.g. name@agentmail.to", text: $model.settings.mailFrom)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button {
                        Task { await sendTest() }
                    } label: {
                        HStack {
                            Text("Send a test email")
                            if testing { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(testing || !Mailer.isSetUp(model.settings))
                    if let testResult { Text(testResult).font(.footnote).foregroundStyle(.secondary) }
                } header: {
                    Text("Day pack email")
                } footer: {
                    Text(model.settings.mailProvider == .resend
                         ? "An app can't send email unattended by itself, so the pack goes through an email service with your own key. With a free Resend account (resend.com) and the default From address, you can send to the email address you signed up with."
                         : "Uses your AgentMail account: paste an AgentMail API key and the address of the inbox to send from.")
                }

                Section {
                    Picker("Pick up", selection: $model.settings.sensitivity) {
                        Text("Clear speech nearby").tag(0)
                        Text("Normal").tag(1)
                        Text("Quiet speech too").tag(2)
                    }
                    Stepper("A conversation ends after \(Int(model.settings.silenceToClose / 60)) min of silence",
                            value: $model.settings.silenceToClose, in: 60...600, step: 60)
                    Toggle("Stop listening once the day pack is sent", isOn: $model.settings.stopAfterPack)
                } header: {
                    Text("Listening")
                } footer: {
                    Text("Higher sensitivity catches more, but records more background noise and uses a little more battery. Phone calls are not captured: iOS gives the microphone to the call.")
                }

                Section {
                    Picker("Make notes", selection: $model.settings.processing) {
                        ForEach(Settings.Processing.allCases) { Text($0.title).tag($0) }
                    }
                    Toggle("Keep audio after transcribing", isOn: $model.settings.keepAudio)
                    Stepper("Keep notes for \(model.settings.keepDays) days", value: $model.settings.keepDays, in: 7...365, step: 7)
                } header: {
                    Text("Battery and storage")
                } footer: {
                    Text("Listening itself is light. Transcribing is the heavier step: to save the most battery, do it only while charging or at the end of the day. In Low Power Mode it always waits. Audio is deleted as soon as it's transcribed unless you keep it.")
                }

                Section {
                    Toggle("Use my calendar to label conversations", isOn: $model.settings.useCalendar)
                        .onChange(of: model.settings.useCalendar) { _, on in
                            if on { Task { if await !CalendarContext.requestAccess() { model.settings.useCalendar = false } } }
                        }
                    TextField("Speech language (e.g. en-AU). Empty = iPhone language", text: $model.settings.language)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                } header: {
                    Text("Understanding")
                }

                Section {
                    SecureField(hasCalendarLink ? "Link saved. Paste a new one to replace it." : "Paste the calendar's published link (ICS)", text: $calendarLink)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .onSubmit { Task { await saveCalendarLink() } }
                    if !calendarLink.isEmpty { Button("Save and check link") { Task { await saveCalendarLink() } } }
                    if hasCalendarLink {
                        Button {
                            Task { await checkCalendar() }
                        } label: {
                            HStack {
                                Text("Refresh now")
                                if checkingCalendar { Spacer(); ProgressView() }
                            }
                        }
                        .disabled(checkingCalendar)
                        Button("Remove work calendar", role: .destructive) {
                            Keychain.calendarLink = nil
                            WorkCalendar.forget()
                            hasCalendarLink = false
                            calendarResult = nil
                        }
                    }
                    if let calendarResult { Text(calendarResult).font(.footnote).foregroundStyle(.secondary) }
                } header: {
                    Text("Work calendar")
                } footer: {
                    Text("For a calendar that isn't on this iPhone. In Outlook on the web: Settings › Calendar › Shared calendars › Publish a calendar, choose \"Can view all details\", and copy the ICS link. Earshot reads meeting titles, who's invited and the invitation text from it, and uses them to label conversations and name the people in them. The link is kept in the Keychain and fetched only from this iPhone; like your notes, the meeting details for a conversation are sent to Claude with its transcript. Anyone with the link can read the calendar, so check your organisation allows publishing it.")
                }

                Section {
                    NavigationLink("Diagnostics") { DiagnosticsView() }
                } footer: {
                    Text("A record of what the app did and when (never what was said). Useful if something doesn't arrive.")
                }

                Section {
                    Text("Recording other people can be restricted by law and by workplace rules, and the rules differ between states and countries. Make sure the people you talk to know, and pause Earshot when a conversation shouldn't be recorded.")
                        .font(.footnote).foregroundStyle(.secondary)
                } header: {
                    Text("Recording other people")
                }
            }
            .navigationTitle("Settings")
        }
    }

    private var packTime: Binding<Date> {
        Binding {
            model.packTime(on: Date())
        } set: { date in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
            model.settings.packHour = parts.hour ?? 18
            model.settings.packMinute = parts.minute ?? 0
        }
    }

    private func saveKeys() {
        if !claudeKey.isEmpty { Keychain.claudeKey = claudeKey; claudeKey = "" }
        if !mailKey.isEmpty { Keychain.mailKey = mailKey; mailKey = "" }
        hasClaudeKey = Keychain.claudeKey != nil
        hasMailKey = Keychain.mailKey != nil
        // Anything that was waiting on a key can go ahead now.
        Task { await model.processPending(force: true) }
    }

    private func saveCalendarLink() async {
        guard !calendarLink.isEmpty else { return }
        guard WorkCalendar.feedURL(for: calendarLink) != nil else {
            calendarResult = WorkCalendar.FeedError.badLink.localizedDescription
            return
        }
        Keychain.calendarLink = calendarLink
        calendarLink = ""
        hasCalendarLink = true
        WorkCalendar.forget()
        await checkCalendar()
    }

    private func checkCalendar() async {
        checkingCalendar = true
        defer { checkingCalendar = false }
        do {
            try await WorkCalendar.refresh(force: true)
            calendarResult = WorkCalendar.summary()
        } catch {
            calendarResult = error.localizedDescription
        }
    }

    private func sendTest() async {
        testing = true
        defer { testing = false }
        do {
            try await Mailer.send(subject: "Earshot test email", html: "<p>Email is set up. Your day pack will arrive here.</p>",
                                  text: "Email is set up. Your day pack will arrive here.", settings: model.settings)
            testResult = "Sent. Check your inbox (and spam folder)."
        } catch {
            testResult = error.localizedDescription
        }
    }
}

/// The app's own record of events, for working out what happened while the phone was in a pocket.
struct DiagnosticsView: View {
    @EnvironmentObject private var model: AppModel
    @State private var text = Log.text

    var body: some View {
        ScrollView {
            Text(text.isEmpty ? "Nothing recorded yet." : text)
                .font(.caption.monospaced())
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
                .padding()
        }
        .defaultScrollAnchor(.bottom)
        .navigationTitle("Diagnostics")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button { text = Log.text } label: { Image(systemName: "arrow.clockwise") }
                ShareLink(item: text) { Image(systemName: "square.and.arrow.up") }
            }
        }
        .safeAreaInset(edge: .bottom) {
            Button {
                Task {
                    await model.processPending(force: true)
                    text = Log.text
                }
            } label: {
                Text("Process waiting conversations now").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .padding()
        }
    }
}
