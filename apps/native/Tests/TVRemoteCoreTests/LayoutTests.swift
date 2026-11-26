import Foundation
import Testing
import TVRemoteCore

@Test func philipsAreaUsesPhysicalBottomAndUsableTop() throws {
    let bounds = DesktopRect(left: -1007, top: -1440, width: 3440, height: 1440)
    let withMenuBar = DesktopDisplay(id: "display", name: "PHL 346E2C", bounds: bounds,
        workArea: DesktopRect(left: -1007, top: -1410, width: 3440, height: 1410))
    let withoutMenuBar = DesktopDisplay(id: "display", name: "PHL 346E2C", bounds: bounds, workArea: bounds)
    let region = DisplayLayout.philips.region
    #expect(region.usableArea(on: withMenuBar) == DesktopRect(left: 713, top: -1410, width: 1720, height: 906))
    #expect(region.usableArea(on: withoutMenuBar) == DesktopRect(left: 713, top: -1440, width: 1720, height: 936))
    #expect(DisplayLayout.philips.display(in: [withMenuBar, withoutMenuBar]) == nil)
}

@Test func olderLayoutsKeepTheirIdentifierAndStackedPlacement() throws {
    let json = """
        {"id":"11111111-1111-4111-8111-111111111111","name":"Saved area","displayID":"external",
        "displayName":"External","region":{"x":0.5,"y":0,"width":0.5,"height":0.65}}
        """
    let layout = try JSONDecoder().decode(DisplayLayout.self, from: Data(json.utf8))
    let bounds = DesktopRect(left: -1007, top: -1440, width: 3440, height: 1440)
    let display = DesktopDisplay(id: "external", name: "External", bounds: bounds,
        workArea: DesktopRect(left: -1007, top: -1410, width: 3440, height: 1410))
    #expect(layout.id.uuidString == "11111111-1111-4111-8111-111111111111")
    #expect(layout.arrangement == .stacked)
    #expect(layout.customSlots.isEmpty)
    #expect(layout.resolvedSlots(in: [display])?.map(\.bounds) == [
        DesktopRect(left: 713, top: -1410, width: 1720, height: 449),
        DesktopRect(left: 713, top: -953, width: 1720, height: 449)
    ])
    #expect(try JSONDecoder().decode(DisplayLayout.self, from: JSONEncoder().encode(layout)) == layout)
}

@Test func layoutResolvesOrderedWindowsAcrossDifferentDisplays() throws {
    let frame = DesktopRect(left: -1920, top: -360, width: 1920, height: 1080)
    let external = DesktopDisplay(id: "external", name: "External", bounds: frame,
        workArea: DesktopRect(left: -1920, top: -330, width: 1920, height: 1050))
    let internalFrame = DesktopRect(left: 0, top: 0, width: 1513, height: 982)
    let builtIn = DesktopDisplay(id: "built-in", name: "Built-in", bounds: internalFrame, workArea: internalFrame)
    var layout = DisplayLayout(name: "My layout", displayID: "built-in", displayName: "Built-in", region: .fullDisplay,
                               arrangement: .sideBySide)
    let sideBySide = try #require(layout.resolvedSlots(in: [external, builtIn]))
    #expect(sideBySide.map(\.bounds) == [
        DesktopRect(left: 0, top: 0, width: 752, height: 982),
        DesktopRect(left: 760, top: 0, width: 753, height: 982)
    ])
    layout.customSlots = layout.suggestedCustomSlots(in: [external, builtIn])
    layout.arrangement = .custom
    #expect(layout.resolvedSlots(in: [external, builtIn]) == sideBySide)
    layout.customSlots[1] = DisplayPlacement(displayID: "external", displayName: "External",
        region: LayoutRegion(x: 0.25, y: 0, width: 0.5, height: 0.5))
    let custom = try #require(layout.resolvedSlots(in: [external, builtIn]))
    #expect(custom.map(\.display.id) == ["built-in", "external"])
    #expect(custom[1].bounds == DesktopRect(left: -1440, top: -330, width: 960, height: 510))
    #expect(layout.resolvedSlots(in: [builtIn]) == nil)
    #expect(try JSONDecoder().decode(DisplayLayout.self, from: JSONEncoder().encode(layout)) == layout)
}
