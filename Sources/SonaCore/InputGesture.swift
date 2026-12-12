import Foundation

/// All times are monotonic seconds. The adapter only needs a one-shot wakeup at `deadline`.
public struct InputGesture {
    public struct Flags: OptionSet {
        public let rawValue: UInt8
        public init(rawValue: UInt8) { self.rawValue = rawValue }
        public static let control = Flags(rawValue: 1)
        public static let option = Flags(rawValue: 2)
        public static let other = Flags(rawValue: 4)
    }

    public enum Key {
        case leftControl, rightControl, leftOption, rightOption, other

        fileprivate var flag: Flags {
            switch self {
            case .leftControl, .rightControl: return .control
            case .leftOption, .rightOption: return .option
            case .other: return .other
            }
        }
    }

    /// Cumulative event counters, not key identities. Pointer movement invalidates
    /// a Control gesture but doesn't undo an otherwise ordinary placement click.
    public struct Activity: Equatable {
        fileprivate let other: UInt64
        fileprivate let leftButton: UInt64
        private let motion: UInt64

        public init(other: UInt64 = 0, leftButton: UInt64 = 0, motion: UInt64 = 0) {
            self.other = other
            self.leftButton = leftButton
            self.motion = motion
        }

        /// Allow pointer movement and at most the down/up of a Lens action.
        /// Typing, scrolling or switching chats invalidates an automatic reply.
        public func unchanged(since previous: Activity, allowingLensClick: Bool = false) -> Bool {
            guard other == previous.other, leftButton >= previous.leftButton else { return false }
            return leftButton - previous.leftButton <= (allowingLensClick ? 2 : 0)
        }
    }

    private enum Press: Equatable {
        case idle, single(Key, TimeInterval), chord(Key, Key, TimeInterval), releasing(Key, TimeInterval), blocked
    }

    private enum Click {
        case down(UInt64), settling(Activity, TimeInterval)
    }

    private var press = Press.idle
    private var click: Click?
    private var lastActivity = Activity()
    private var primeUntil: TimeInterval?
    private var ownsEscape = false

    public init() {}

    public private(set) var isActive = false
    public var awaitingClick = false {
        didSet { if !awaitingClick { click = nil } }
    }

    public var needsEscape: Bool { isActive || primeUntil != nil || ownsEscape }

    // Observe keys during a candidate press too, so a chord that reaches the
    // session but isn't counted as a physical keystroke still vetoes Control.
    // This does not give the candidate ownership of Escape.
    public var needsKeys: Bool {
        switch press {
        case .single, .chord, .releasing: return true
        case .idle, .blocked: return needsEscape
        }
    }

    public var deadline: TimeInterval? {
        if case let .settling(_, time) = click { return time }
        // A second press inside the double-tap window reserves it until release.
        guard case .idle = press else { return nil }
        return primeUntil
    }

    public mutating func setActive(_ active: Bool) -> [ShortcutAction] {
        guard active != isActive else { return [] }
        isActive = active
        return interrupt()
    }

    public mutating func reset() -> [ShortcutAction] {
        press = .idle
        ownsEscape = false
        return interrupt()
    }

    public mutating func interrupt() -> [ShortcutAction] {
        click = nil
        if press != .idle { press = .blocked }
        return discardPrime()
    }

    private mutating func discardPrime() -> [ShortcutAction] {
        guard primeUntil != nil else { return [] }
        primeUntil = nil
        return [.discardPrime]
    }

    public mutating func flagsChanged(_ key: Key, held: Flags, at time: TimeInterval,
                                      activity: Activity = Activity()) -> [ShortcutAction] {
        click = nil
        var actions = activity == lastActivity ? [] : interrupt()
        lastActivity = activity
        if !ownsEscape && key != .other && !held.contains(.other) {
            switch press {
            case .idle where held == key.flag:
                if key.flag == .option {
                    actions += discardPrime()
                } else if let end = primeUntil, time >= end {
                    // A late timer must not turn a new press into a double-tap.
                    primeUntil = nil
                    actions.append(.tap)
                }
                press = .single(key, time)
                return actions

            case let .single(first, start) where time >= start:
                if key == first && held.isEmpty {
                    press = .idle
                    guard key.flag == .control else { return actions }
                    if time >= start + 0.420 { return actions + discardPrime() + [.hold] }
                    if isActive { return actions + [.tap] }
                    if primeUntil != nil { return actions + discardPrime() + [.doubleTap] }
                    primeUntil = time + 0.230
                    return actions + [.prime]
                }
                if first.flag != key.flag && held == [.control, .option], time < start + 0.420 {
                    press = .chord(first, key, start)
                    return actions + discardPrime()
                }

            case let .chord(first, second, start) where key == first || key == second:
                let remaining = key == first ? second : first
                if held == remaining.flag {
                    press = .releasing(remaining, start)
                    return actions
                }

            case let .releasing(last, start) where key == last && held.isEmpty:
                press = .idle
                return time >= start && time < start + 0.420 ? actions + [.translate] : actions

            default: break
            }
        }
        // Never reinterpret the tail of an interrupted chord as a fresh press.
        press = held.isEmpty ? .idle : .blocked
        return actions + discardPrime()
    }

    public mutating func escape(down: Bool, plain: Bool, repeated: Bool = false)
        -> (swallow: Bool, actions: [ShortcutAction]) {
        if ownsEscape {
            ownsEscape = down
            return (true, [])
        }
        guard down, plain, !repeated, needsEscape else { return (false, interrupt()) }
        ownsEscape = true
        _ = interrupt()
        return (true, [.cancel])
    }

    public mutating func leftButton(down: Bool, ordinary: Bool, at time: TimeInterval,
                                    activity: Activity = Activity()) -> [ShortcutAction] {
        let previous = click
        let actions = interrupt()
        guard awaitingClick, ordinary, !ownsEscape, press == .idle else { return actions }
        if down {
            click = .down(activity.other)
        } else if case let .down(count) = previous, count == activity.other {
            click = .settling(activity, time + 0.120)
        }
        return actions
    }

    public mutating func expire(at time: TimeInterval, activity: Activity = Activity()) -> [ShortcutAction] {
        guard let deadline, time >= deadline else { return [] }
        if case let .settling(release, _) = click {
            click = nil
            guard activity.other == release.other, activity.leftButton == release.leftButton else { return [] }
            return [.place]
        }
        guard activity == lastActivity else { return interrupt() }
        primeUntil = nil
        return [.tap]
    }
}
