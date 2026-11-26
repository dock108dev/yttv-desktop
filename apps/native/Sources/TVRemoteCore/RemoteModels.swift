import Foundation

public enum Provider: String, Codable, CaseIterable, Hashable, Sendable {
    case youtubeTV = "yttv"
    case primeVideo = "prime-video"
    case youtube
    case netflix

    public var label: String {
        switch self {
        case .youtubeTV: "YouTube TV"
        case .primeVideo: "Prime Video"
        case .youtube: "YouTube"
        case .netflix: "Netflix"
        }
    }
}

public enum SlotPosition: String, Codable, CaseIterable, Identifiable, Sendable {
    case top, bottom

    public var id: Self { self }
    public var label: String { rawValue.capitalized }
}

public enum LaunchAction: Codable, Hashable, Sendable {
    case youtubeChannel(id: String)
    case primeEvent(URL)
    case providerPage(URL)
    case unresolved

    public var label: String {
        switch self {
        case .youtubeChannel: "Resolve current channel in YouTube TV"
        case .primeEvent: "Open Prime Video event page"
        case .providerPage: "Open provider page"
        case .unresolved: "Launch target unresolved"
        }
    }
}

public enum MatchStatus: String, Codable, Hashable, Sendable {
    case verified, unverified, conflicting

    public var label: String {
        switch self {
        case .verified: "Matched"
        case .unverified: "Unverified match"
        case .conflicting: "Conflicting listings"
        }
    }
}

public enum GuidePeriod: String, Codable, CaseIterable, Identifiable, Sendable {
    case now, upcoming, unscheduled

    public var id: Self { self }
    public var label: String { rawValue.capitalized }
}

public struct ProgramListing: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let provider: Provider
    public let channel: String?
    public let startsAt: Date?
    public let endsAt: Date?
    public let source: String
    public let observedAt: Date
    public let expiresAt: Date?
    public let action: LaunchAction
    public let matchStatus: MatchStatus
    public let scheduleHint: GuidePeriod?
    public let scheduleText: String?

    public init(id: String, title: String, provider: Provider, channel: String? = nil, startsAt: Date? = nil,
                endsAt: Date? = nil, source: String, observedAt: Date, expiresAt: Date? = nil,
                action: LaunchAction, matchStatus: MatchStatus, scheduleHint: GuidePeriod? = nil,
                scheduleText: String? = nil) {
        self.id = id
        self.title = title
        self.provider = provider
        self.channel = channel
        self.startsAt = startsAt
        self.endsAt = endsAt
        self.source = source
        self.observedAt = observedAt
        self.expiresAt = expiresAt
        self.action = action
        self.matchStatus = matchStatus
        self.scheduleHint = scheduleHint
        self.scheduleText = scheduleText
    }

    public func period(at date: Date) -> GuidePeriod? {
        if let startsAt, startsAt > date { return .upcoming }
        if let endsAt, endsAt <= date { return nil }
        if startsAt != nil, endsAt != nil { return .now }
        return isStale(at: date) ? .unscheduled : scheduleHint ?? .unscheduled
    }

    public func matches(_ search: String) -> Bool {
        search.isEmpty || [title, channel ?? "", provider.label].contains { $0.localizedStandardContains(search) }
    }

    public func isStale(at date: Date) -> Bool { expiresAt.map { $0 <= date } ?? false }
}

public struct ViewingSetup: Codable, Identifiable, Hashable, Sendable {
    public let id: UUID
    public var name: String
    public var top: ProgramListing
    public var bottom: ProgramListing
    public var layoutID: UUID

    public init(id: UUID = UUID(), name: String, top: ProgramListing, bottom: ProgramListing, layoutID: UUID) {
        self.id = id
        self.name = name
        self.top = top
        self.bottom = bottom
        self.layoutID = layoutID
    }
}

public struct SlotCapabilities: Codable, Hashable, Sendable {
    public var playPause: Bool
    public var mute: Bool
    public var volume: Bool

    public init(playPause: Bool = false, mute: Bool = false, volume: Bool = false) {
        self.playPause = playPause
        self.mute = mute
        self.volume = volume
    }

    public var labels: [String] {
        [playPause ? "Play and pause" : nil, mute ? "Mute" : nil, volume ? "Volume" : nil].compactMap { $0 }
    }
}

public enum SlotPhase: String, Codable, Hashable, Sendable {
    case empty, opening, ready, playing, attention, failed, closed, unknown

    public var label: String {
        switch self {
        case .empty: "Empty"
        case .opening: "Opening"
        case .ready: "Ready"
        case .playing: "Playing"
        case .attention: "Native action needed"
        case .failed: "Needs retry"
        case .closed: "Closed"
        case .unknown: "Status unavailable"
        }
    }
}

public struct SlotState: Codable, Identifiable, Hashable, Sendable {
    public var id: SlotPosition { position }
    public let position: SlotPosition
    public let title: String?
    public let provider: Provider?
    public let phase: SlotPhase
    public let detail: String?
    public let canFocus: Bool
    public let canRetry: Bool
    public let capabilities: SlotCapabilities?

    public init(position: SlotPosition, title: String? = nil, provider: Provider? = nil, phase: SlotPhase,
                detail: String? = nil, canFocus: Bool = false, canRetry: Bool = false,
                capabilities: SlotCapabilities? = nil) {
        self.position = position
        self.title = title
        self.provider = provider
        self.phase = phase
        self.detail = detail
        self.canFocus = canFocus
        self.canRetry = canRetry
        self.capabilities = capabilities
    }
}

public struct RemoteSnapshot: Codable, Hashable, Sendable {
    public let guide: [ProgramListing]
    public let setups: [ViewingSetup]
    public let slots: [SlotState]
    public let bridgeStatus: String
    public let guideUpdatedAt: Date?

    public init(guide: [ProgramListing], setups: [ViewingSetup], slots: [SlotState], bridgeStatus: String,
                guideUpdatedAt: Date?) {
        self.guide = guide
        self.setups = setups
        self.slots = slots
        self.bridgeStatus = bridgeStatus
        self.guideUpdatedAt = guideUpdatedAt
    }
}

public enum RemoteAction: Codable, Hashable, Sendable {
    case snapshot
    case start(setupID: UUID)
    case focus(SlotPosition)
    case retry(SlotPosition)
}

public struct RemoteRequest: Codable, Hashable, Sendable {
    public let id: UUID
    public let action: RemoteAction

    public init(id: UUID = UUID(), action: RemoteAction) {
        self.id = id
        self.action = action
    }
}

public struct RemoteResponse: Codable, Hashable, Sendable {
    public let id: UUID
    public let snapshot: RemoteSnapshot
    public let message: String?
    public let success: Bool

    public init(id: UUID, snapshot: RemoteSnapshot, message: String? = nil, success: Bool = true) {
        self.id = id
        self.snapshot = snapshot
        self.message = message
        self.success = success
    }
}
