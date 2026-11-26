import Foundation

public struct DesktopRect: Codable, Hashable, Sendable {
    public let left: Double
    public let top: Double
    public let width: Double
    public let height: Double

    public init(left: Double, top: Double, width: Double, height: Double) {
        self.left = left
        self.top = top
        self.width = width
        self.height = height
    }

    public var right: Double { left + width }
    public var bottom: Double { top + height }

    public func intersection(_ other: Self) -> Self? {
        let x = max(left, other.left)
        let y = max(top, other.top)
        let width = min(right, other.right) - x
        let height = min(bottom, other.bottom) - y
        guard width > 0, height > 0 else { return nil }
        return Self(left: x, top: y, width: width, height: height)
    }

    fileprivate var inwardIntegral: Self? {
        // A normalized edge reconstructed from a browser-reported integer may differ
        // from that integer by floating-point noise. Keep the Chrome preview aligned.
        func snap(_ edge: Double) -> Double {
            let rounded = edge.rounded()
            return abs(edge - rounded) <= 0.00000001 ? rounded : edge
        }
        let x = ceil(snap(left)), y = ceil(snap(top))
        let width = floor(snap(right)) - x, height = floor(snap(bottom)) - y
        guard width > 0, height > 0 else { return nil }
        return Self(left: x, top: y, width: width, height: height)
    }
}

public struct DesktopDisplay: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let bounds: DesktopRect
    public let workArea: DesktopRect

    public init(id: String, name: String, bounds: DesktopRect, workArea: DesktopRect) {
        self.id = id
        self.name = name
        self.bounds = bounds
        self.workArea = workArea
    }
}

public struct LayoutRegion: Codable, Hashable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public static let fullDisplay = LayoutRegion(x: 0, y: 0, width: 1, height: 1)

    public init?(area: DesktopRect, on display: DesktopDisplay) {
        let bounds = display.bounds
        guard bounds.width > 0, bounds.height > 0 else { return nil }
        self.init(x: (area.left - bounds.left) / bounds.width,
                  y: (area.top - bounds.top) / bounds.height,
                  width: area.width / bounds.width, height: area.height / bounds.height)
        guard isValid else { return nil }
    }

    public var isValid: Bool {
        [x, y, width, height].allSatisfy(\.isFinite) && x >= 0 && y >= 0 && width > 0 && height > 0
            && x + width <= 1.000001 && y + height <= 1.000001
    }

    public func usableArea(on display: DesktopDisplay) -> DesktopRect? {
        guard isValid else { return nil }
        let b = display.bounds
        let left = b.left + b.width * x
        let top = b.top + b.height * y
        let right = b.left + b.width * (x + width)
        let bottom = b.top + b.height * (y + height)
        return DesktopRect(left: left, top: top, width: right - left, height: bottom - top)
            .intersection(display.workArea)?.inwardIntegral
    }
}

public enum LayoutArrangement: String, Codable, CaseIterable, Identifiable, Sendable {
    case stacked = "top-bottom"
    case sideBySide = "side-by-side"
    case custom

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .stacked: "Stacked"
        case .sideBySide: "Side by Side"
        case .custom: "Custom"
        }
    }
}

public struct DisplayPlacement: Codable, Hashable, Sendable {
    public var displayID: String?
    public var displayName: String
    public var region: LayoutRegion

    public init(displayID: String? = nil, displayName: String, region: LayoutRegion) {
        self.displayID = displayID
        self.displayName = displayName
        self.region = region
    }

    public func display(in displays: [DesktopDisplay]) -> DesktopDisplay? {
        if let display = displays.first(where: { $0.id == displayID && $0.name == displayName }) { return display }
        let matches = displays.filter { $0.name.caseInsensitiveCompare(displayName) == .orderedSame }
        return matches.count == 1 ? matches[0] : nil
    }
}

public struct ResolvedDisplaySlot: Hashable, Sendable {
    public let display: DesktopDisplay
    public let bounds: DesktopRect
}

public struct DisplayLayout: Codable, Identifiable, Hashable, Sendable {
    public let id: UUID
    public var name: String
    public var displayID: String?
    public var displayName: String
    public var region: LayoutRegion
    public var arrangement: LayoutArrangement
    public var customSlots: [DisplayPlacement]

    public init(id: UUID = UUID(), name: String, displayID: String? = nil, displayName: String, region: LayoutRegion,
                arrangement: LayoutArrangement = .stacked, customSlots: [DisplayPlacement] = []) {
        self.id = id
        self.name = name
        self.displayID = displayID
        self.displayName = displayName
        self.region = region
        self.arrangement = arrangement
        self.customSlots = customSlots
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, displayID, displayName, region, arrangement, customSlots
    }

    public init(from decoder: Decoder) throws {
        let row = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: try row.decode(UUID.self, forKey: .id), name: try row.decode(String.self, forKey: .name),
                  displayID: try row.decodeIfPresent(String.self, forKey: .displayID),
                  displayName: try row.decode(String.self, forKey: .displayName),
                  region: try row.decode(LayoutRegion.self, forKey: .region),
                  arrangement: try row.decodeIfPresent(LayoutArrangement.self, forKey: .arrangement) ?? .stacked,
                  customSlots: try row.decodeIfPresent([DisplayPlacement].self, forKey: .customSlots) ?? [])
    }

    public var isValid: Bool {
        switch arrangement {
        case .stacked, .sideBySide: region.isValid
        case .custom: customSlots.count == 2 && customSlots.allSatisfy { $0.region.isValid && !$0.displayName.isEmpty }
        }
    }

    public func display(in displays: [DesktopDisplay]) -> DesktopDisplay? {
        DisplayPlacement(displayID: displayID, displayName: displayName, region: region).display(in: displays)
    }

    public func resolvedSlots(in displays: [DesktopDisplay]) -> [ResolvedDisplaySlot]? {
        guard isValid else { return nil }
        let slots: [ResolvedDisplaySlot]
        if arrangement == .custom {
            slots = customSlots.compactMap { placement in
                guard let display = placement.display(in: displays), let bounds = placement.region.usableArea(on: display) else { return nil }
                return ResolvedDisplaySlot(display: display, bounds: bounds)
            }
        } else {
            guard let display = display(in: displays), let area = region.usableArea(on: display) else { return nil }
            let horizontal = arrangement == .sideBySide
            let gap: Double = 8
            let usableLength = (horizontal ? area.width : area.height) - gap
            let leading = floor(usableLength / 2)
            let trailing = usableLength - leading
            let first = horizontal
                ? DesktopRect(left: area.left, top: area.top, width: leading, height: area.height)
                : DesktopRect(left: area.left, top: area.top, width: area.width, height: leading)
            let second = horizontal
                ? DesktopRect(left: first.right + gap, top: area.top, width: trailing, height: area.height)
                : DesktopRect(left: area.left, top: first.bottom + gap, width: area.width, height: trailing)
            slots = [first, second].map { ResolvedDisplaySlot(display: display, bounds: $0) }
        }
        // Match quadbox's Chrome outer-window minimum. The worker checks again at dispatch.
        guard slots.count == 2, slots.allSatisfy({ $0.bounds.width >= 480 && $0.bounds.height >= 320 }) else { return nil }
        return slots
    }

    public func suggestedCustomSlots(in displays: [DesktopDisplay]) -> [DisplayPlacement] {
        if customSlots.count == 2 { return customSlots }
        if let slots = resolvedSlots(in: displays) {
            return slots.compactMap { slot in
                guard let region = LayoutRegion(area: slot.bounds, on: slot.display) else { return nil }
                return DisplayPlacement(displayID: slot.display.id, displayName: slot.display.name, region: region)
            }
        }
        return [LayoutRegion(x: 0, y: 0, width: 1, height: 0.5), LayoutRegion(x: 0, y: 0.5, width: 1, height: 0.5)]
            .map { DisplayPlacement(displayID: displayID, displayName: displayName, region: $0) }
    }

    public static let philips = DisplayLayout(id: UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1)),
        name: "Philips · Right side", displayName: "PHL 346E2C",
        region: LayoutRegion(x: 0.5, y: 0, width: 0.5, height: 0.65))
}
