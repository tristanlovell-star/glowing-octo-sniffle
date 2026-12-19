import SwiftUI
import UIKit

// The playful parts of the kids' screens: the buddy that reacts when tapped, the mystery sticker
// chest, challenges from the grown-ups, and the small animations that make progress feel good.

// MARK: - Small animations

/// Pops a view in with a bounce when it first appears.
private struct PopIn: ViewModifier {
    var delay: Double
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .scaleEffect(shown ? 1 : 0.2)
            .opacity(shown ? 1 : 0)
            .onAppear {
                withAnimation(.spring(response: 0.4, dampingFraction: 0.55).delay(delay)) { shown = true }
            }
    }
}

extension View {
    func popIn(delay: Double = 0) -> some View { modifier(PopIn(delay: delay)) }
}

/// A ring of emoji that flies outwards once and fades. Give it a new `id` to fire it again.
struct EmojiBurst: View {
    var emoji: [String]
    var distance: CGFloat = 78
    @State private var out = false

    var body: some View {
        ZStack {
            ForEach(0..<8, id: \.self) { index in
                let angle = Double(index) / 8 * 2 * Double.pi
                Text(emoji[index % max(emoji.count, 1)])
                    .font(.title3)
                    .offset(x: out ? CGFloat(cos(angle)) * distance : 0, y: out ? CGFloat(sin(angle)) * distance : 0)
                    .scaleEffect(out ? 1.2 : 0.3)
                    .opacity(out ? 0 : 1)
            }
        }
        .allowsHitTesting(false)
        .onAppear {
            withAnimation(.easeOut(duration: 0.8)) { out = true }
        }
    }
}

// MARK: - The buddy

/// The kid's character inside their points ring. It breathes, and when tapped it hops, throws
/// out a burst of emoji and says something.
struct KidBuddy: View {
    var avatar: String
    /// Points from today's quests, which fill the ring.
    var points: Int

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var breathing = false
    @State private var hop = false
    @State private var burst = 0
    @State private var saying: String?
    @State private var sayCount = 0

    private var fraction: Double { min(Double(points) / Double(KidGame.maxPerDay), 1) }

    /// What the buddy says depends on how the day is going.
    private var lines: [String] {
        switch fraction {
        case ..<0.2:
            return ["Let's go! Which quest first?", "I'm ready when you are!", "A glass of water is an easy first point.", "Want to play outside?"]
        case ..<0.6:
            return ["Nice start! Keep it rolling.", "You're warming up!", "Snap your next plate for a point.", "High five! ✋"]
        case ..<1:
            return ["Wow, look at that ring!", "So close to a perfect day!", "You're on fire today!", "Just a little more!"]
        default:
            return ["PERFECT DAY! You're a legend.", "Every quest done. Amazing!", "I'm doing a happy dance!"]
        }
    }

    private var burstEmoji: [String] {
        fraction >= 1 ? ["🏆", "⭐️", "🎉"] : fraction >= 0.6 ? ["🔥", "⭐️", "💪"] : ["✨", "💜", "⭐️"]
    }

    var body: some View {
        ZStack {
            Circle().stroke(Color.purple.opacity(0.18), lineWidth: 10)
            Circle().trim(from: 0, to: fraction)
                .stroke(fraction >= 1 ? Color.green : Color.purple, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.spring(response: 0.8, dampingFraction: 0.65), value: points)
            Text(avatar)
                .font(.system(size: 44))
                .scaleEffect(breathing ? 1.07 : 1)
                .scaleEffect(hop ? 1.3 : 1)
                .rotationEffect(.degrees(hop ? -14 : 0))
                .offset(y: hop ? -8 : 0)
            if burst > 0 {
                EmojiBurst(emoji: burstEmoji).id(burst)
            }
        }
        .frame(width: 96, height: 96)
        .overlay(alignment: .top) {
            if let saying {
                Text(saying)
                    .font(.caption.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.purple, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: 170)
                    .offset(x: 36, y: -44)
                    .transition(.scale(scale: 0.5, anchor: .bottom).combined(with: .opacity))
                    .allowsHitTesting(false)
            }
        }
        .contentShape(Circle())
        .onTapGesture { play() }
        .accessibilityLabel(Text("Your buddy. \(points) points today. Tap to play."))
        .accessibilityAddTraits(.isButton)
        .onAppear {
            guard !reduceMotion, !breathing else { return }
            withAnimation(.easeInOut(duration: 1.6).repeatForever(autoreverses: true)) { breathing = true }
        }
    }

    private func play() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        burst += 1
        withAnimation(.spring(response: 0.22, dampingFraction: 0.35)) { hop = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.45)) { hop = false }
        }
        sayCount += 1
        let mine = sayCount
        withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) { saying = lines[(sayCount - 1) % lines.count] }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) {
            if sayCount == mine { withAnimation(.easeOut(duration: 0.25)) { saying = nil } }
        }
    }
}

// MARK: - Water

/// A row of drops to tap: one for each glass.
struct WaterDrops: View {
    var count: Int
    var goal: Int
    var onSet: (Int) -> Void

    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<min(max(goal, count), 10), id: \.self) { index in
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    // Tapping the last full drop empties it; tapping any other fills up to it.
                    onSet(index + 1 == count ? index : index + 1)
                } label: {
                    Image(systemName: index < count ? "drop.fill" : "drop")
                        .font(.title3)
                        .foregroundStyle(index < count ? Color.blue : Color.secondary.opacity(0.6))
                        .scaleEffect(index < count ? 1.15 : 1)
                        .frame(width: 26, height: 30)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Glass \(index + 1)")
            }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.5), value: count)
    }
}

// MARK: - Mystery chest

/// Finish three quests and a present appears with a sticker inside, once a day.
struct ChestCard: View {
    /// How many quests are finished today.
    var finished: Int
    @EnvironmentObject private var store: AppStore
    @State private var wiggle = false

    var body: some View {
        let unlocked = finished >= KidGame.chestNeeds
        HStack(spacing: 14) {
            if store.chestOpenedToday {
                Text(store.data.stickers.last ?? "🌟")
                    .font(.system(size: 40))
                    .frame(width: 60, height: 60)
                    .background(Color.yellow.opacity(0.2), in: Circle())
                    .popIn()
                VStack(alignment: .leading, spacing: 3) {
                    Text("Today's sticker").font(.subheadline.weight(.semibold))
                    Text("\(Set(store.data.stickers).count) of \(KidGame.stickerBook.count) in your book. Come back tomorrow for another!")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            } else if unlocked {
                Text("🎁")
                    .font(.system(size: 44))
                    .rotationEffect(.degrees(wiggle ? 9 : -9))
                    .scaleEffect(wiggle ? 1.08 : 1)
                    .frame(width: 60, height: 60)
                    .onAppear {
                        withAnimation(.easeInOut(duration: 0.22).repeatForever(autoreverses: true)) { wiggle = true }
                    }
                VStack(alignment: .leading, spacing: 3) {
                    Text("Mystery sticker unlocked!").font(.subheadline.weight(.bold))
                    Text("Tap to open it.").font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "hand.tap.fill").font(.title2).foregroundStyle(.purple)
            } else {
                Text("🎁")
                    .font(.system(size: 40))
                    .grayscale(1)
                    .opacity(0.45)
                    .frame(width: 60, height: 60)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Mystery sticker").font(.subheadline.weight(.semibold))
                    HStack(spacing: 6) {
                        ForEach(0..<KidGame.chestNeeds, id: \.self) { index in
                            Image(systemName: index < finished ? "star.fill" : "star")
                                .foregroundStyle(index < finished ? Color.yellow : Color.secondary)
                                .scaleEffect(index < finished ? 1.2 : 1)
                        }
                        Text("Finish \(KidGame.chestNeeds) quests to unlock").font(.caption).foregroundStyle(.secondary)
                    }
                    .animation(.spring(response: 0.35, dampingFraction: 0.5), value: finished)
                }
                Spacer(minLength: 0)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            if unlocked && !store.chestOpenedToday {
                RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color.purple, lineWidth: 2)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            guard unlocked, !store.chestOpenedToday else { return }
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            store.openChest()
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(unlocked && !store.chestOpenedToday ? .isButton : [])
    }
}

// MARK: - Challenges from the grown-ups

/// A challenge a grown-up set for today, with its bonus points.
struct KidChallengeCard: View {
    var challenge: FamilyChallenge
    @EnvironmentObject private var store: AppStore

    var body: some View {
        let done = store.challengeDone(challenge)
        let from = store.family?.members.first { $0.id == challenge.from }?.name ?? "A grown-up"
        let progress = done ? 1 : KidGame.progress(of: challenge, day: store.kidToday,
                                                   questPoints: KidGame.questPoints(on: Date(), data: store.data))
        HStack(spacing: 12) {
            Text(challenge.emoji)
                .font(.title)
                .frame(width: 50, height: 50)
                .background((done ? Color.green : Color.orange).opacity(0.2), in: Circle())
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("CHALLENGE FROM \(from.uppercased())").font(.caption2.weight(.bold)).foregroundStyle(.orange)
                    Spacer()
                    Text(done ? "+\(challenge.bonus) ✓" : "+\(challenge.bonus) bonus")
                        .font(.caption.weight(.bold).monospacedDigit())
                        .foregroundStyle(done ? Color.green : Color.orange)
                }
                Text(challenge.title).font(.subheadline.weight(.semibold))
                if challenge.kind != "custom" {
                    ProgressView(value: progress).tint(done ? .green : .orange)
                        .animation(.easeOut(duration: 0.6), value: progress)
                } else if !done {
                    Text("Tap the tick when you've done it.").font(.caption).foregroundStyle(.secondary)
                }
            }
            if challenge.kind == "custom" && !done {
                Button {
                    store.completeChallenge(challenge)
                } label: {
                    Image(systemName: "checkmark")
                        .font(.subheadline.weight(.bold))
                        .frame(width: 38, height: 38)
                        .background(Color.orange, in: Circle())
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("I did it")
            }
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke((done ? Color.green : Color.orange).opacity(0.7), lineWidth: 2))
        .popIn()
    }
}

// MARK: - Rewards extras

/// One coin for every dollar earned this week, popping in one after another.
struct CoinRow: View {
    var dollars: Double

    var body: some View {
        let coins = min(Int(dollars), 15)
        if coins > 0 {
            HStack(spacing: 2) {
                ForEach(0..<coins, id: \.self) { index in
                    Text("🪙").font(.title3).popIn(delay: 0.2 + Double(index) * 0.07)
                }
                Spacer(minLength: 0)
            }
            .accessibilityHidden(true)
        }
    }
}

/// A badge that spins when tapped.
struct BadgeTile: View {
    var badge: KidGame.Badge
    @State private var spin = 0.0

    var body: some View {
        VStack(spacing: 4) {
            Text(badge.emoji)
                .font(.system(size: 36))
                .opacity(badge.earned ? 1 : 0.25)
                .rotation3DEffect(.degrees(spin), axis: (x: 0, y: 1, z: 0))
            Text(badge.title).font(.subheadline.weight(.semibold))
            Text(badge.detail).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, minHeight: 104)
        .padding(10)
        .background(badge.earned ? Color.yellow.opacity(0.16) : Color(.secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture {
            UIImpactFeedbackGenerator(style: badge.earned ? .medium : .light).impactOccurred()
            withAnimation(.spring(response: 0.7, dampingFraction: 0.6)) { spin += badge.earned ? 360 : 20 }
            if !badge.earned {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.4)) { spin -= 20 }
                }
            }
        }
    }
}

/// Every sticker there is, with the ones collected so far filled in.
struct StickerBook: View {
    var owned: [String]
    @State private var bounced: String?

    var body: some View {
        let have = Set(owned)
        VStack(spacing: 8) {
            SectionTitle("Sticker book · \(have.count) of \(KidGame.stickerBook.count)")
            VStack(alignment: .leading, spacing: 10) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 8), spacing: 8) {
                    ForEach(KidGame.stickerBook, id: \.self) { sticker in
                        let mine = have.contains(sticker)
                        Text(mine ? sticker : "?")
                            .font(mine ? Font.title2 : Font.headline.weight(.bold))
                            .foregroundStyle(Color.secondary.opacity(0.5))
                            .frame(maxWidth: .infinity, minHeight: 36)
                            .background(mine ? Color.yellow.opacity(0.18) : Color(.tertiarySystemFill),
                                        in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                            .scaleEffect(bounced == sticker ? 1.5 : 1)
                            .zIndex(bounced == sticker ? 1 : 0)
                            .onTapGesture {
                                guard mine else { return }
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                withAnimation(.spring(response: 0.25, dampingFraction: 0.4)) { bounced = sticker }
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                                    withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) {
                                        if bounced == sticker { bounced = nil }
                                    }
                                }
                            }
                    }
                }
                Text("Finish \(KidGame.chestNeeds) quests in a day to open that day's mystery sticker.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(14)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }
}

// MARK: - Moving backgrounds

/// Stars that twinkle, bubbles that rise or soft lights that drift, depending on the theme.
struct ThemeParticles: View {
    var theme: KidTheme

    /// A steady pseudo-random number for dot `index`, so the dots don't jump when the screen redraws.
    private func value(_ index: Int, _ salt: Double) -> Double {
        let raw = sin(Double(index) * 12.9898 + salt * 78.233) * 43758.5453
        return raw - floor(raw)
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20)) { timeline in
            Canvas { context, size in
                let t = timeline.date.timeIntervalSinceReferenceDate
                for index in 0..<28 {
                    let baseX = value(index, 1)
                    let baseY = value(index, 2)
                    let dot = 3 + value(index, 3) * 7
                    let speed = 0.012 + value(index, 4) * 0.03
                    let phase = value(index, 5) * 6.283
                    var x = baseX * size.width
                    var y = baseY * size.height
                    var opacity = 0.5
                    var radius = dot
                    switch theme {
                    case .space:
                        // Twinkling stars that stay put.
                        opacity = 0.25 + 0.6 * abs(sin(t * (0.6 + speed * 30) + phase))
                        radius = dot * 0.45
                    case .ocean:
                        // Bubbles rising.
                        var travelled = (baseY - t * speed).truncatingRemainder(dividingBy: 1)
                        if travelled < 0 { travelled += 1 }
                        y = travelled * size.height
                        x += sin(t * 1.3 + phase) * 10
                        opacity = 0.35
                    case .forest:
                        // Fireflies wandering.
                        x += sin(t * 0.5 + phase) * 26
                        y += cos(t * 0.4 + phase * 1.7) * 22
                        opacity = 0.2 + 0.5 * abs(sin(t * 1.1 + phase))
                        radius = dot * 0.5
                    default:
                        // Soft lights drifting down.
                        var travelled = (baseY + t * speed * 0.7).truncatingRemainder(dividingBy: 1)
                        if travelled < 0 { travelled += 1 }
                        y = travelled * size.height
                        x += sin(t * 0.7 + phase) * 16
                        opacity = 0.3
                        radius = dot * 1.3
                    }
                    let rect = CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)
                    if theme == .ocean {
                        context.stroke(Path(ellipseIn: rect), with: .color(.white.opacity(opacity + 0.25)), lineWidth: 1.5)
                    }
                    context.fill(Path(ellipseIn: rect), with: .color((theme == .forest ? Color.yellow : Color.white).opacity(opacity)))
                }
            }
        }
        .allowsHitTesting(false)
    }
}
