import Foundation

/// An app came to the front. Was that the owner, or an agent that works in it?
/// When it's an agent the app goes back, so it never gets in the owner's way. When it's the owner it stays, always: a second try counts as the owner in any case.
public struct Front: Sendable {
    /// How many seconds ago the owner really did something. What agents send to an app is never counted.
    public struct Signs: Sendable {
        /// Clicked on something else than the app that was in front: the app itself, the Dock, the desktop, Mission Control.
        public var clickedAway = Double.infinity
        /// Clicked inside the app that was in front, such as on a link.
        public var clickedInside = Double.infinity
        /// Let go of Command, as after Command-Tab.
        public var command = Double.infinity
        /// Pressed Return, as in Spotlight.
        public var enter = Double.infinity
        /// Swiped to another space.
        public var swiped = Double.infinity
        public init() {}
        /// The last thing the owner did, of any kind.
        var any: Double { min(clickedAway, clickedInside, command, enter, swiped) }
    }
    private var held: [String: Date] = [:]          // apps an agent works in, and until when they stay back
    private var pushed: [String: Date] = [:]        // when an app was sent back last
    public init() {}

    /// An agent starts something in this app that could bring it forward.
    public mutating func hold(_ app: String, _ seconds: Double, now: Date = .now) { held[app] = max(held[app] ?? now, now.addingTimeInterval(seconds)) }

    /// The owner asked for this app, so it may come.
    public mutating func free(_ app: String) { held[app] = nil; pushed[app] = nil }

    /// True when the app may stay in front.
    public mutating func isOwners(_ app: String, _ s: Signs, now: Date = .now) -> Bool {
        guard let until = held[app], until > now else { return true }
        let again = pushed[app].map { now.timeIntervalSince($0) < 8 && s.any < now.timeIntervalSince($0) } ?? false
        if s.clickedAway < 5 || s.clickedInside < 1 || s.command < 1 || s.enter < 1.5 || s.swiped < 1.5 || again { free(app); return true }
        pushed[app] = now; return false
    }
}
