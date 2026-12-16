import Foundation

/// Decides, from loudness alone, whether someone is probably speaking.
///
/// This is the cheap first filter that lets the app listen all day without recording all day:
/// it costs almost nothing to run, and anything it lets through that isn't speech (a door, traffic)
/// is thrown away later when transcription finds no words in it.
///
/// It tracks the background noise level, which drops quickly when the room goes quiet and creeps up
/// slowly in steady noise, and calls it speech when the level stands clearly above that.
struct VoiceGate {
    struct Config: Equatable {
        /// How far above the background (dB) sound must be to open the gate.
        var openMargin: Float = 10
        /// Once open, how far above the background it must stay to count as still speaking.
        var closeMargin: Float = 5
        /// Sound must stay loud this long before the gate opens, so clicks and bumps don't trigger it.
        var onset: TimeInterval = 0.15
        /// The gate stays open this long after the last loud moment, to bridge pauses between words.
        var hangover: TimeInterval = 1.2
        /// Nothing quieter than this is ever treated as speech.
        var absoluteMinimum: Float = -52
        /// How fast the background estimate rises in steady noise, dB per second.
        var floorRise: Float = 0.5
    }

    var config = Config()
    private(set) var floor: Float = -50
    private(set) var isOpen = false
    private var loudFor: TimeInterval = 0
    private var quietFor: TimeInterval = 0

    /// Feed one slice of audio: its level in dBFS and how long it lasted. Returns whether the gate is open.
    @discardableResult
    mutating func feed(level: Float, duration: TimeInterval) -> Bool {
        if level < floor {
            floor += (level - floor) * min(1, Float(duration) / 0.4)
        } else {
            floor += min(level - floor, Float(duration) * config.floorRise)
        }
        floor = min(max(floor, -70), -25)

        let margin = isOpen ? config.closeMargin : config.openMargin
        let loud = level > floor + margin && level > config.absoluteMinimum
        if loud {
            loudFor += duration
            quietFor = 0
            if !isOpen && loudFor >= config.onset { isOpen = true }
        } else {
            quietFor += duration
            loudFor = 0
            if isOpen && quietFor >= config.hangover { isOpen = false }
        }
        return isOpen
    }

    mutating func reset() {
        isOpen = false
        loudFor = 0
        quietFor = 0
    }
}

/// Groups speech into engagements: a conversation starts when someone speaks and ends after a long
/// enough silence. Very short bursts are dropped, and very long ones are split so no single recording
/// gets unwieldy.
struct SegmentLogic {
    struct Config: Equatable {
        /// Silence that ends an engagement.
        var closeAfterSilence: TimeInterval = 120
        /// Engagements with less speech than this are discarded.
        var minSpeech: TimeInterval = 8
        /// Engagements are split after this much speech.
        var maxSpeech: TimeInterval = 45 * 60
    }

    enum Event: Equatable {
        case none
        case open
        case close(keep: Bool)
    }

    var config = Config()
    private(set) var isActive = false
    private(set) var speech: TimeInterval = 0
    private var silence: TimeInterval = 0

    mutating func feed(speaking: Bool, duration: TimeInterval) -> Event {
        if speaking {
            silence = 0
            if !isActive {
                isActive = true
                speech = duration
                return .open
            }
            speech += duration
            if speech >= config.maxSpeech { return close() }
            return .none
        }
        guard isActive else { return .none }
        silence += duration
        return silence >= config.closeAfterSilence ? close() : .none
    }

    /// Ends the current engagement now (pause, stop, end of day).
    mutating func close() -> Event {
        guard isActive else { return .none }
        let keep = speech >= config.minSpeech
        isActive = false
        speech = 0
        silence = 0
        return .close(keep: keep)
    }
}
