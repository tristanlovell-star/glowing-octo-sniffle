import SwiftUI
import UIKit

/// How a kid's screens look: their character, their background, and the celebrations.
enum KidLook {
    static let avatars = ["🦊", "🐯", "🦁", "🐼", "🐨", "🦄", "🐙", "🦖", "🐶", "🐱", "🐸", "🐵", "🦉", "🦈", "🐬", "🦋",
                          "🐲", "🦕", "🐧", "🦒", "🚀", "⚽️", "🏀", "🎮", "🎸", "🛹", "🌟", "⚡️", "🌈", "🔥", "👑", "🤖",
                          "👾", "🥷", "🧙", "🦸"]

    static func colours(_ theme: KidTheme) -> [Color] {
        switch theme {
        case .plain: return [Color(.systemGroupedBackground), Color(.systemGroupedBackground)]
        case .sky: return [Color(red: 0.45, green: 0.72, blue: 1.0), Color(red: 0.72, green: 0.6, blue: 1.0)]
        case .sunset: return [Color(red: 1.0, green: 0.62, blue: 0.3), Color(red: 1.0, green: 0.42, blue: 0.62)]
        case .forest: return [Color(red: 0.4, green: 0.8, blue: 0.5), Color(red: 0.2, green: 0.62, blue: 0.62)]
        case .ocean: return [Color(red: 0.3, green: 0.85, blue: 0.9), Color(red: 0.2, green: 0.45, blue: 0.9)]
        case .candy: return [Color(red: 1.0, green: 0.55, blue: 0.8), Color(red: 1.0, green: 0.85, blue: 0.4)]
        case .space: return [Color(red: 0.2, green: 0.15, blue: 0.5), Color(red: 0.05, green: 0.05, blue: 0.2)]
        }
    }
}

/// The background behind a kid's screens: the theme they picked, or their own photo.
struct KidBackground: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let kid = store.data.kid
        ZStack {
            Color(.systemGroupedBackground)
            if let photo = AppStore.loadPhoto(kid.backgroundPhoto) {
                GeometryReader { proxy in
                    Image(uiImage: photo)
                        .resizable()
                        .scaledToFill()
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .clipped()
                }
                // Softened so the cards and text on top stay easy to read.
                Color(.systemBackground).opacity(0.25)
            } else if let theme = KidTheme(rawValue: kid.theme ?? "plain"), theme != .plain {
                LinearGradient(colors: KidLook.colours(theme), startPoint: .topLeading, endPoint: .bottomTrailing)
                    .opacity(0.6)
                if !reduceMotion { ThemeParticles(theme: theme) }
            }
        }
        .ignoresSafeArea()
    }
}

/// Where a kid changes their character and background. No PIN: this part is theirs.
struct KidCustomiseSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    Card {
                        Text("Your character").font(.headline)
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 6), spacing: 8) {
                            ForEach(KidLook.avatars, id: \.self) { avatar in
                                Button {
                                    store.data.kid.avatar = avatar
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                } label: {
                                    Text(avatar)
                                        .font(.title)
                                        .frame(maxWidth: .infinity, minHeight: 46)
                                        .background(store.data.kid.avatar == avatar ? Color.purple.opacity(0.28) : Color(.tertiarySystemFill),
                                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    Card {
                        Text("Your background").font(.headline)
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 10) {
                            ForEach(KidTheme.allCases) { theme in
                                Button {
                                    store.data.kid.theme = theme.rawValue
                                    store.data.kid.backgroundPhoto = nil
                                } label: {
                                    VStack(spacing: 4) {
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .fill(LinearGradient(colors: KidLook.colours(theme), startPoint: .topLeading, endPoint: .bottomTrailing))
                                            .frame(height: 54)
                                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                .stroke(selected(theme) ? Color.purple : Color(.separator), lineWidth: selected(theme) ? 3 : 1))
                                        Text(theme.title).font(.caption).foregroundStyle(Color.primary)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        Divider()
                        Text("Or use your own photo").font(.subheadline)
                        if store.data.kid.backgroundPhoto != nil {
                            StoredPhoto(file: store.data.kid.backgroundPhoto)
                                .frame(maxWidth: .infinity)
                                .frame(height: 120)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        PhotoSourceButtons(maxSelection: 1) { images in
                            if let jpeg = images.first?.downscaledJPEG(maxEdge: 1600) {
                                store.data.kid.backgroundPhoto = AppStore.savePhoto(jpeg)
                            }
                        }
                    }
                }
                .padding(16)
            }
            .background { KidBackground() }
            .navigationTitle("Make it yours")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        // Show the new character to the family too.
                        let avatar = store.data.kid.avatar
                        if store.data.familyLink != nil, store.data.familyLink?.avatar != avatar {
                            Task { await store.updateFamilyProfile(avatar: avatar) }
                        }
                        dismiss()
                    }
                }
            }
        }
    }

    private func selected(_ theme: KidTheme) -> Bool {
        store.data.kid.backgroundPhoto == nil && (store.data.kid.theme ?? "plain") == theme.rawValue
    }
}

// MARK: - Celebrations

struct Celebration: Identifiable, Equatable {
    let id = UUID()
    var emoji: String
    var title: String
    var points: Int
    /// Big ones get confetti and stay a little longer.
    var big: Bool
}

/// A burst of confetti with the points just earned. Tap anywhere to dismiss.
struct CelebrationOverlay: View {
    var celebration: Celebration
    /// Called with this celebration's id when it's finished, so a late timer can't close a newer one.
    var onDone: (UUID) -> Void

    @State private var start = Date()
    @State private var shown = false

    private struct Piece {
        var x: Double
        var delay: Double
        var speed: Double
        var wobble: Double
        var size: Double
        var colour: Color
    }

    private let pieces: [Piece] = {
        let colours: [Color] = [.purple, .orange, .pink, .yellow, .green, .blue, .red, .mint]
        return (0..<110).map { index in
            Piece(x: Double.random(in: 0...1), delay: Double.random(in: 0...0.9), speed: Double.random(in: 0.45...0.9),
                  wobble: Double.random(in: 2...6), size: Double.random(in: 6...12), colour: colours[index % colours.count])
        }
    }()

    var body: some View {
        ZStack {
            Color.black.opacity(shown ? 0.28 : 0).ignoresSafeArea()
            if celebration.big {
                TimelineView(.animation) { timeline in
                    Canvas { context, size in
                        let t = timeline.date.timeIntervalSince(start)
                        for piece in pieces {
                            let age = t - piece.delay
                            guard age > 0 else { continue }
                            let y = -20 + age * piece.speed * size.height
                            guard y < size.height + 20 else { continue }
                            let x = piece.x * size.width + sin(age * piece.wobble) * 18
                            let rect = CGRect(x: x, y: y, width: piece.size, height: piece.size * (0.5 + 0.5 * abs(cos(age * piece.wobble))))
                            context.fill(Path(roundedRect: rect, cornerRadius: 2), with: .color(piece.colour))
                        }
                    }
                }
                .ignoresSafeArea()
                .allowsHitTesting(false)
            }
            VStack(spacing: 8) {
                Text(celebration.emoji).font(.system(size: celebration.big ? 84 : 60))
                    .rotationEffect(.degrees(shown ? 0 : -30))
                if celebration.points > 0 {
                    Text("+\(celebration.points) point\(celebration.points == 1 ? "" : "s")")
                        .font(.system(size: celebration.big ? 40 : 30, weight: .heavy, design: .rounded))
                        .foregroundStyle(.purple)
                }
                Text(celebration.title).font(.headline).multilineTextAlignment(.center)
            }
            .padding(28)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
            .scaleEffect(shown ? 1 : 0.4)
            .opacity(shown ? 1 : 0)
        }
        .contentShape(Rectangle())
        .onTapGesture { onDone(celebration.id) }
        .onAppear {
            start = Date()
            withAnimation(.spring(response: 0.45, dampingFraction: 0.55)) { shown = true }
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            // Stays up in screenshots.
            guard !ProcessInfo.processInfo.arguments.contains("-demo") else { return }
            let stay = celebration.big ? 3.2 : 1.6
            let id = celebration.id
            DispatchQueue.main.asyncAfter(deadline: .now() + stay) { onDone(id) }
        }
    }
}
