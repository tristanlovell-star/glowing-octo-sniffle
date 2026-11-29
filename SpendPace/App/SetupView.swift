import SwiftUI

/// First run: paste a PocketSmith developer key.
struct SetupView: View {
    @EnvironmentObject private var model: AppModel
    @State private var key = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Image(systemName: "chart.bar.fill")
                            .font(.largeTitle)
                            .foregroundStyle(.green)
                        Text("Connect PocketSmith")
                            .font(.title2.bold())
                        Text("Spend Pace reads your transactions and forecast straight from PocketSmith to show how the pay month is tracking.")
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 6)
                }

                Section {
                    SecureField("Developer key", text: $key)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button {
                        Task { await model.connect(key: key) }
                    } label: {
                        if model.isLoading {
                            ProgressView()
                        } else {
                            Text("Connect")
                        }
                    }
                    .disabled(key.trimmingCharacters(in: .whitespaces).isEmpty || model.isLoading)
                } header: {
                    Text("Developer key")
                } footer: {
                    VStack(alignment: .leading, spacing: 8) {
                        if let error = model.errorMessage {
                            Text(error).foregroundStyle(.red)
                        }
                        Text("In PocketSmith on the web: Settings → Security & connections → Manage developer keys → create a key and paste it here.")
                        Text("The key is stored only in this iPhone's Keychain and is sent only to api.pocketsmith.com. The app only ever reads data.")
                    }
                }
            }
            .navigationTitle("Spend Pace")
        }
    }
}
