import AppKit
@preconcurrency import ApplicationServices
import Foundation
import OSLog
import TVRemoteCore

@MainActor
final class MacBrowser {
    final class Window {
        fileprivate let application: NSRunningApplication
        fileprivate let element: AXUIElement
        fileprivate var primePlayBinding: (tab: AXUIElement, document: AXUIElement)?
        var primePlayWasRequested: Bool { primePlayBinding != nil }

        fileprivate init(application: NSRunningApplication, element: AXUIElement) {
            self.application = application
            self.element = element
        }
    }

    enum WindowStatus: Equatable {
        case open(DesktopRect?)
        case closed
        case unavailable
    }

    enum PrimeTitlePlayResult {
        case requested, notOnTitlePage
    }

    enum Navigation {
        case back, forward

        fileprivate var toolbarLabel: String { self == .back ? "Back" : "Forward" }
    }

    typealias PrimeNavigation = Navigation

    private let chromeID = "com.google.Chrome"
    private let diagnostics = Logger(subsystem: "local.yttvdesktop.tvremote.mac", category: "PrimeControls")
    private var chromeURL: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: chromeID) }
    var isChromeInstalled: Bool { chromeURL != nil }
    var hasAccessibility: Bool { AXIsProcessTrusted() }

    func requestAccessibility() {
        let prompt = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(prompt)
    }

    func open(_ url: URL, bounds: DesktopRect) async throws -> Window {
        guard hasAccessibility else { throw Failure.accessibility }
        guard let executable = chromeURL.flatMap({ Bundle(url: $0)?.executableURL }) else {
            throw Failure.chromeUnavailable
        }
        let launch = try BrowserWindowHandoff(destination: url)
        let browserWindows = NSRunningApplication.runningApplications(withBundleIdentifier: chromeID)
            .map { ($0.processIdentifier, windows(for: $0) ?? []) }
        let before = Dictionary(browserWindows, uniquingKeysWith: { first, _ in first })
        let preparationURL = try await launch.start()
        defer { launch.stop() }

        // The normal Chrome process forwards new-window requests through its profile
        // singleton. No separate profile, sign-in, debug port or page permission is used.
        let command = Process()
        command.executableURL = executable
        command.arguments = ["--new-window", preparationURL.absoluteString]
        command.standardInput = FileHandle.nullDevice
        command.standardOutput = FileHandle.nullDevice
        command.standardError = FileHandle.nullDevice
        try command.run()

        let window = try await preparedWindow(titled: launch.title, excluding: before)
        do {
            try await place(window, bounds: bounds)
            // Only now permit the local preparation navigation to reach the provider.
            try await launch.redirect()
            return window
        } catch {
            if !launch.didRedirect, hasPreparationTitle(launch.title, in: window.element) {
                closePreparationWindow(window)
            }
            throw error
        }
    }

    func status(of window: Window) -> WindowStatus {
        guard hasAccessibility else { return .unavailable }
        if window.application.isTerminated { return .closed }
        guard let current = windows(for: window.application) else { return .unavailable }
        if current.contains(where: { CFEqual($0, window.element) }) {
            return .open(readBounds(window.element))
        }
        var role: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(window.element, kAXRoleAttribute as CFString, &role)
        if result == .invalidUIElement { return .closed }
        if result == .success { return .open(nil) }
        return .unavailable
    }

    func bounds(of window: Window) -> DesktopRect? {
        if case .open(let bounds) = status(of: window) { return bounds }
        return nil
    }

    func focus(_ window: Window) throws {
        try requireWindow(window)
        if attribute(window.element, kAXMinimizedAttribute) as? Bool == true {
            guard AXUIElementSetAttributeValue(window.element, kAXMinimizedAttribute as CFString, kCFBooleanFalse) == .success
            else { throw Failure.focus }
        }
        _ = window.application.activate()
        guard AXUIElementPerformAction(window.element, kAXRaiseAction as CFString) == .success else {
            throw Failure.focus
        }
    }

    // Prime starts with the title's own button. A request is not a playback observation.
    func playPrime(_ window: Window, titleURL: URL) async throws -> PrimeTitlePlayResult {
        guard let expectedTitle = MacPrimeControls.title(titleURL) else { throw Failure.primeTitle }
        let application = try await focusedApplication(for: window)
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        var stage = "waiting for the Chrome accessibility tree"
        repeat {
            guard hasExactFocus(window, application: application) else { throw Failure.focus }
            if let page = browserPage(in: window, missing: { stage = $0 }) {
                stage = "waiting for a provider destination"
                guard let url = page.url, !isPreparationURL(url) else {
                    try await Task.sleep(for: .milliseconds(200))
                    continue
                }
                guard MacPrimeControls.title(url) == expectedTitle else { return .notOnTitlePage }
                stage = "looking for the title's Play or Watch control"
                if let button = try titlePlayButton(in: page.document, missing: { stage = $0 }) {
                    guard hasExactFocus(window, application: application), let current = browserPage(in: window),
                          CFEqual(current.document, page.document), CFEqual(current.tab, page.tab),
                          current.url.flatMap(MacPrimeControls.title) == expectedTitle,
                          isEnabledButton(button, matches: MacPrimeControls.isTitlePlayLabel) else { throw Failure.primeTitle }
                    // AX may report a delivery error even when Chrome processed it. Never repeat it here.
                    guard AXUIElementPerformAction(button, kAXPressAction as CFString) == .success
                    else { throw Failure.primeCommand }
                    window.primePlayBinding = (page.tab, page.document)
                    return .requested
                }
            }
            try await Task.sleep(for: .milliseconds(200))
        } while ContinuousClock.now < deadline
        diagnostics.notice("Prime Play unavailable at stage: \(stage, privacy: .public)")
        throw Failure.primeTitleControl
    }

    func togglePrimePlayback(_ window: Window, titleURL: URL) async throws {
        guard let binding = window.primePlayBinding,
              let expectedTitle = MacPrimeControls.title(titleURL) else { throw Failure.primePlayerFocus }
        guard CGPreflightPostEventAccess() else { throw Failure.primeKeyboardPermission }
        let application = try await focusedApplication(for: window)
        guard let page = browserPage(in: window), page.url.flatMap(MacPrimeControls.title) == expectedTitle,
              CFEqual(page.tab, binding.tab), CFEqual(page.document, binding.document),
              let focused = elementAttribute(application, kAXFocusedUIElementAttribute),
              isPrimePlayerFocus(focused, in: page.document),
              hasExactFocus(window, application: application) else { throw Failure.primePlayerFocus }
        // Amazon documents Space in the focused player.
        guard postKey(49, to: window) else { throw Failure.primeCommand }
    }

    private func isPrimePlayerFocus(_ focused: AXUIElement, in document: AXUIElement) -> Bool {
        if CFEqual(focused, document) { return true }
        // Prime moves focus from its detail button into the named player region without
        // changing the title document. Only accept that region in the bound document.
        guard hasRole(focused, kAXGroupRole as String) || hasRole(focused, "AXLandmarkRegion"),
              hasAccessibilityName(focused, matches: MacPrimeControls.isPlayerLabel) else { return false }
        return isDescendant(focused, of: document)
    }

    private func isDescendant(_ element: AXUIElement, of document: AXUIElement) -> Bool {
        var descendant = element
        for _ in 0..<24 {
            guard let parent = elementAttribute(descendant, kAXParentAttribute), !CFEqual(parent, descendant) else { return false }
            if CFEqual(parent, document) { return true }
            descendant = parent
        }
        return false
    }

    func navigatePrime(_ window: Window, direction: PrimeNavigation, titleURL: URL) async throws {
        guard let expectedTitle = MacPrimeControls.title(titleURL) else { throw Failure.primeTitle }
        try await navigate(window, direction: direction, unavailable: .primeNavigation, commandFailure: .primeCommand,
                           accepts: { MacPrimeControls.isNavigationPage($0, for: expectedTitle) },
                           beforeDispatch: { window.primePlayBinding = nil })
    }

    func togglePlayback(_ window: Window, provider: Provider, destination: URL) async throws {
        guard let key = Self.playbackKey(for: provider), MacProviderLinks.isNavigationPage(destination, provider: provider)
        else { throw Failure.playbackTarget(provider) }
        guard CGPreflightPostEventAccess() else { throw Failure.keyboardPermission(provider) }

        let application = try await focusedApplication(for: window)
        guard let page = browserPage(in: window), let url = page.url,
              let playback = Self.playbackIdentity(in: url, destination: destination, provider: provider)
        else { throw Failure.playbackTarget(provider) }
        guard let focused = elementAttribute(application, kAXFocusedUIElementAttribute),
              isVideoFocus(focused, in: page.document, provider: provider) else { throw Failure.playerFocus(provider) }

        // Browsing windows may use a player the owner selected there. Before sending
        // input, verify the very same tab, document, watch identity, and keyboard focus.
        guard let current = browserPage(in: window), let currentURL = current.url,
              MacProviderLinks.playbackIdentity(currentURL, provider: provider) == playback,
              CFEqual(current.tab, page.tab), CFEqual(current.document, page.document),
              let currentFocus = elementAttribute(application, kAXFocusedUIElementAttribute), CFEqual(currentFocus, focused),
              hasExactFocus(window, application: application) else { throw Failure.playerFocus(provider) }
        guard postKey(key, to: window) else { throw Failure.playbackCommand(provider) }
    }

    func navigate(_ window: Window, direction: Navigation, provider: Provider, destination: URL) async throws {
        guard Self.playbackKey(for: provider) != nil, MacProviderLinks.isNavigationPage(destination, provider: provider)
        else { throw Failure.navigation(provider) }
        try await navigate(window, direction: direction, unavailable: .navigation(provider), commandFailure: .playbackCommand(provider),
                           accepts: { MacProviderLinks.isNavigationPage($0, provider: provider) })
    }

    // The services publish distinct in-player shortcuts. Do not use a system media key.
    private static func playbackKey(for provider: Provider) -> CGKeyCode? {
        switch provider {
        case .youtube: 40 // K
        case .netflix: 49 // Space
        case .youtubeTV, .primeVideo: nil
        }
    }

    static func playbackIdentity(in url: URL, destination: URL, provider: Provider) -> String? {
        guard MacProviderLinks.isNavigationPage(destination, provider: provider),
              let active = MacProviderLinks.playbackIdentity(url, provider: provider) else { return nil }
        switch MacProviderLinks.mediaIdentity(for: destination, provider: provider) {
        case .youtube(let expected), .netflixWatch(let expected): return expected == active ? active : nil
        default: return active
        }
    }

    private func isVideoFocus(_ focused: AXUIElement, in document: AXUIElement, provider: Provider) -> Bool {
        if CFEqual(focused, document) { return true }
        let isNamedPlayer = (hasRole(focused, kAXGroupRole as String) || hasRole(focused, "AXLandmarkRegion"))
            && hasAccessibilityName(focused) { label in
                let name = label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                return name == "video player" || (provider == .youtube && name == "youtube video player")
            }
        return (hasRole(focused, "AXVideo") || isNamedPlayer) && isDescendant(focused, of: document)
    }

    private func postKey(_ key: CGKeyCode, to window: Window) -> Bool {
        guard let down = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: true),
              let up = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: false) else { return false }
        down.flags = []
        up.flags = []
        down.postToPid(window.application.processIdentifier)
        up.postToPid(window.application.processIdentifier)
        return true
    }

    private func navigate(_ window: Window, direction: Navigation, unavailable: Failure, commandFailure: Failure,
                          accepts: (URL) -> Bool, beforeDispatch: () -> Void = {}) async throws {
        let application = try await focusedApplication(for: window)
        guard let page = browserPage(in: window), let url = page.url, accepts(url),
              let toolbar = page.toolbar, let nodes = accessibilityTree(from: toolbar, maximum: 64, stoppingAt: []),
              let button = uniqueButton(in: nodes, matches: { $0 == direction.toolbarLabel }),
              let current = browserPage(in: window), current.url == url,
              CFEqual(current.document, page.document), CFEqual(current.tab, page.tab),
              hasExactFocus(window, application: application) else { throw unavailable }
        beforeDispatch()
        guard AXUIElementPerformAction(button, kAXPressAction as CFString) == .success else { throw commandFailure }
    }

    private struct BrowserPage {
        let document: AXUIElement
        let tab: AXUIElement
        let url: URL?
        let toolbar: AXUIElement?
    }

    private func focusedApplication(for window: Window) async throws -> AXUIElement {
        try requireWindow(window)
        let application = AXUIElementCreateApplication(window.application.processIdentifier)
        AXUIElementSetMessagingTimeout(application, 0.5)
        // Chromium uses the application role query to expose its accessibility tree to assistive clients.
        _ = attribute(application, kAXRoleAttribute)
        if !hasExactFocus(window, application: application) { try focus(window) }
        let deadline = ContinuousClock.now.advanced(by: .seconds(1))
        repeat {
            if hasExactFocus(window, application: application) { return application }
            try await Task.sleep(for: .milliseconds(50))
        } while ContinuousClock.now < deadline
        throw Failure.focus
    }

    private func hasExactFocus(_ window: Window, application: AXUIElement) -> Bool {
        guard hasAccessibility, NSWorkspace.shared.frontmostApplication?.processIdentifier == window.application.processIdentifier,
              let candidate = elementAttribute(application, kAXFocusedWindowAttribute) else { return false }
        return CFEqual(candidate, window.element)
    }

    private func browserPage(in window: Window, missing: (String) -> Void = { _ in }) -> BrowserPage? {
        // Stop at the browser's web area, so inspecting Chrome's window and tab shell
        // never enumerates a playing video or the rest of a provider page.
        let webArea = "AXWebArea"
        let tabGroup = kAXTabGroupRole as String
        guard let shell = accessibilityTree(from: window.element, maximum: 96, stoppingAt: [webArea, tabGroup]),
              !shell.contains(where: isModal) else {
            missing("browser window structure or prompt")
            return nil
        }
        let pages = shell.filter { hasRole($0, webArea) }
        let groups = shell.filter { hasRole($0, tabGroup) }
        guard pages.count == 1, groups.count == 1 else {
            missing("browser document count \(pages.count), tab group count \(groups.count)")
            return nil
        }
        guard let tab = onlySelectedTab(in: groups[0]) else {
            missing("single selected browser tab")
            return nil
        }
        let toolbars = shell.filter { hasRole($0, kAXToolbarRole as String) }
        let document = pages[0]
        let urlValue = attribute(document, kAXURLAttribute)
        let url = (urlValue as? URL) ?? (urlValue as? String).flatMap(URL.init(string:))
        return BrowserPage(document: document, tab: tab, url: url, toolbar: toolbars.count == 1 ? toolbars[0] : nil)
    }

    private func onlySelectedTab(in group: AXUIElement) -> AXUIElement? {
        let tabs: [AXUIElement]
        if let reported = attribute(group, kAXTabsAttribute) as? [AXUIElement], !reported.isEmpty {
            tabs = reported
        } else {
            guard let nodes = accessibilityTree(from: group, maximum: 32, stoppingAt: []) else { return nil }
            tabs = nodes.filter { node in
                hasRole(node, kAXRadioButtonRole as String) || hasRole(node, "AXTabButton")
                    || attribute(node, kAXSubroleAttribute) as? String == "AXTabButton"
            }
        }
        guard tabs.count == 1, let tab = tabs.first,
              (attribute(tab, kAXValueAttribute) as? Bool == true || attribute(tab, kAXSelectedAttribute) as? Bool == true)
        else { return nil }
        return tab
    }

    private func titlePlayButton(in document: AXUIElement, missing: (String) -> Void) throws -> AXUIElement? {
        guard let nodes = accessibilityTree(from: document, maximum: 600,
                                            stoppingAt: ["AXWebArea", kAXDialogSubrole as String]),
              !nodes.contains(where: isModal) else { throw Failure.primeTitleControl }
        let button = uniqueButton(in: nodes, matches: MacPrimeControls.isTitlePlayLabel)
        if button == nil { missing("unique enabled Play or Watch with an explicit press action") }
        return button
    }

    private func uniqueButton(in nodes: [AXUIElement], matches: (String) -> Bool) -> AXUIElement? {
        let buttons = nodes.filter { isEnabledButton($0, matches: matches) }
        guard buttons.count == 1, let button = buttons.first else { return nil }
        var actions: CFArray?
        guard AXUIElementCopyActionNames(button, &actions) == .success,
              (actions as? [String])?.contains(kAXPressAction as String) == true else { return nil }
        return button
    }

    private func isEnabledButton(_ element: AXUIElement, matches: (String) -> Bool) -> Bool {
        guard hasRole(element, kAXButtonRole as String), attribute(element, kAXEnabledAttribute) as? Bool == true
        else { return false }
        return hasAccessibilityName(element, matches: matches)
    }

    private func hasAccessibilityName(_ element: AXUIElement, matches: (String) -> Bool) -> Bool {
        let title = attribute(element, kAXTitleAttribute) as? String
        let description = attribute(element, kAXDescriptionAttribute) as? String
        if [title, description].compactMap({ $0 }).contains(where: matches) { return true }
        guard let label = elementAttribute(element, kAXTitleUIElementAttribute) else { return false }
        return [attribute(label, kAXTitleAttribute), attribute(label, kAXValueAttribute)]
            .compactMap { $0 as? String }.contains(where: matches)
    }

    private func isModal(_ element: AXUIElement) -> Bool {
        hasRole(element, kAXSheetRole as String) || hasRole(element, kAXDialogSubrole as String)
          || (attribute(element, kAXSubroleAttribute) as? String).map { ["AXDialog", "AXApplicationDialog"].contains($0) } == true
          || attribute(element, kAXModalAttribute) as? Bool == true
    }

    private func hasRole(_ element: AXUIElement, _ role: String) -> Bool {
        attribute(element, kAXRoleAttribute) as? String == role
    }

    private func accessibilityTree(from root: AXUIElement, maximum: Int, stoppingAt roles: Set<String>) -> [AXUIElement]? {
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        var nodes = [root]
        var index = 0
        while index < nodes.count {
            guard ContinuousClock.now < deadline else { return nil }
            let element = nodes[index]
            let shouldStop = (attribute(element, kAXRoleAttribute) as? String).map(roles.contains) ?? false
            if index == 0 || !shouldStop {
                let children = attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
                guard children.count <= maximum - nodes.count else { return nil }
                nodes.append(contentsOf: children)
            }
            index += 1
        }
        return nodes
    }

    private func elementAttribute(_ element: AXUIElement, _ name: String) -> AXUIElement? {
        guard let value = attribute(element, name), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private func isPreparationURL(_ url: URL) -> Bool {
        url.scheme == "http" && url.host == "127.0.0.1" && url.path.hasPrefix("/prepare/")
    }

    func place(_ window: Window, bounds: DesktopRect) async throws {
        try requireWindow(window)
        guard let previous = readBounds(window.element) else { throw Failure.windowUnavailable }
        if Self.matches(previous, bounds) { return }
        let actual = await applyBounds(bounds, to: window.element)
        guard let actual, Self.matches(actual, bounds) else {
            let restored = await applyBounds(previous, to: window.element)
            throw Failure.placement(expected: bounds, actual: actual,
                                    restored: restored.map { Self.matches($0, previous) } ?? false)
        }
    }

    static func matches(_ actual: DesktopRect, _ expected: DesktopRect) -> Bool {
        abs(actual.left - expected.left) <= 2 && abs(actual.top - expected.top) <= 2
            && abs(actual.width - expected.width) <= 2 && abs(actual.height - expected.height) <= 2
    }

    private func preparedWindow(titled title: String, excluding before: [pid_t: [AXUIElement]]) async throws -> Window {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(15))
        repeat {
            guard hasAccessibility else { throw Failure.accessibility }
            for app in NSRunningApplication.runningApplications(withBundleIdentifier: chromeID) where !app.isTerminated {
                let previous = before[app.processIdentifier] ?? []
                let matching = windows(for: app)?.filter { candidate in
                    !previous.contains(where: { CFEqual($0, candidate) }) && hasPreparationTitle(title, in: candidate)
                }
                if let matching, matching.count > 1 { throw Failure.windowUnavailable }
                if let element = matching?.first {
                    AXUIElementSetMessagingTimeout(element, 0.5)
                    return Window(application: app, element: element)
                }
            }
            try await Task.sleep(for: .milliseconds(100))
        } while clock.now < deadline
        throw Failure.windowUnavailable
    }

    private func requireWindow(_ window: Window) throws {
        guard hasAccessibility else { throw Failure.accessibility }
        guard !window.application.isTerminated, let current = windows(for: window.application),
              current.contains(where: { CFEqual($0, window.element) }) else {
            throw Failure.windowUnavailable
        }
    }

    private func windows(for app: NSRunningApplication) -> [AXUIElement]? {
        let element = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(element, 0.5)
        return attribute(element, kAXWindowsAttribute) as? [AXUIElement]
    }

    private func hasPreparationTitle(_ title: String, in window: AXUIElement) -> Bool {
        guard let actual = attribute(window, kAXTitleAttribute) as? String else { return false }
        // Chrome can append its brand and profile name to the document's window title.
        let branded = "\(title) - Google Chrome"
        return actual == title || actual == branded || actual.hasPrefix(branded + " - ")
    }

    private func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &result) == .success else { return nil }
        return result
    }

    private func readBounds(_ element: AXUIElement) -> DesktopRect? {
        guard let rawPoint = attribute(element, kAXPositionAttribute), CFGetTypeID(rawPoint) == AXValueGetTypeID(),
              let rawSize = attribute(element, kAXSizeAttribute), CFGetTypeID(rawSize) == AXValueGetTypeID()
        else { return nil }
        var point = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(rawPoint as! AXValue, .cgPoint, &point),
              AXValueGetValue(rawSize as! AXValue, .cgSize, &size) else { return nil }
        return DesktopRect(left: point.x, top: point.y, width: size.width, height: size.height)
    }

    private func applyBounds(_ bounds: DesktopRect, to element: AXUIElement) async -> DesktopRect? {
        var point = CGPoint(x: bounds.left, y: bounds.top)
        var size = CGSize(width: bounds.width, height: bounds.height)
        guard let positionValue = AXValueCreate(.cgPoint, &point), let sizeValue = AXValueCreate(.cgSize, &size)
        else { return nil }

        let atPosition: (DesktopRect) -> Bool = { abs($0.left - bounds.left) <= 2 && abs($0.top - bounds.top) <= 2 }
        let atSize: (DesktopRect) -> Bool = { abs($0.width - bounds.width) <= 2 && abs($0.height - bounds.height) <= 2 }
        // Chrome can apply AX frame changes asynchronously. Let each component settle
        // before writing the next. A resize on the destination display can shift its origin.
        var observed = readBounds(element)
        if observed.map(atSize) != true {
            _ = AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, sizeValue)
            observed = await settledBounds(of: element, matching: atSize)
        }
        if observed.map(atPosition) != true {
            _ = AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, positionValue)
            observed = await settledBounds(of: element, matching: atPosition)
        }
        if observed.map(atSize) != true {
            _ = AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, sizeValue)
            observed = await settledBounds(of: element, matching: atSize)
        }
        if observed.map(atPosition) != true {
            _ = AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, positionValue)
        }
        return await settledBounds(of: element) { Self.matches($0, bounds) }
    }

    private func settledBounds(of element: AXUIElement, matching: (DesktopRect) -> Bool) async -> DesktopRect? {
        let deadline = ContinuousClock.now.advanced(by: .milliseconds(600))
        var actual = readBounds(element)
        var matched = actual.map(matching) == true
        repeat {
            do { try await Task.sleep(for: .milliseconds(50)) }
            catch { return actual }
            actual = readBounds(element)
            let matchesNow = actual.map(matching) == true
            if matched && matchesNow { return actual }
            matched = matchesNow
        } while ContinuousClock.now < deadline
        return actual
    }

    private func closePreparationWindow(_ window: Window) {
        guard (try? requireWindow(window)) != nil,
              let button = attribute(window.element, kAXCloseButtonAttribute), CFGetTypeID(button) == AXUIElementGetTypeID()
        else { return }
        _ = AXUIElementPerformAction(button as! AXUIElement, kAXPressAction as CFString)
    }

    enum Failure: LocalizedError {
        case accessibility, chromeUnavailable, windowUnavailable, focus, handoff, unsupportedURL
        case primeTitle, primeTitleControl, primePlayerFocus, primeKeyboardPermission, primeNavigation, primeCommand
        case playbackTarget(Provider), playerFocus(Provider), keyboardPermission(Provider)
        case navigation(Provider), playbackCommand(Provider)
        case placement(expected: DesktopRect, actual: DesktopRect?, restored: Bool)

        var errorDescription: String? {
            switch self {
            case .accessibility: return "Allow TV Remote in System Settings → Privacy & Security → Accessibility."
            case .chromeUnavailable: return "Google Chrome is required for these viewing windows."
            case .windowUnavailable: return "TV Remote could not identify the new Chrome window. Check Chrome and try again."
            case .placement(let expected, let actual, let restored):
                let observed = actual.map { " Chrome reported \(rectSummary($0))." } ?? " Chrome did not report the resulting bounds."
                let recovery = restored ? "" : " The previous bounds could not be restored."
                return "Could not place the window at \(rectSummary(expected))." + observed + recovery
            case .focus: return "TV Remote could not bring the selected Chrome window forward."
            case .handoff: return "Chrome did not finish opening the provider page. Check its window and try again."
            case .unsupportedURL: return "Choose a supported provider link."
            case .primeTitle: return "The selected Prime title could not be verified. Check the owned Chrome window."
            case .primeTitleControl: return "Prime did not expose one usable Play or Watch button. Check the title and any prompts in Chrome."
            case .primePlayerFocus: return "Prime’s keyboard command needs the selected title and focus in its playback area."
            case .primeKeyboardPermission: return "macOS did not allow TV Remote to send the Prime playback shortcut. Use Space in the Prime window."
            case .primeNavigation: return "This Prime window has no available browser history action in that direction."
            case .primeCommand: return "Chrome could not confirm the control request. Check the Prime window before trying again."
            case .playbackTarget(let provider): return "Open the selected \(provider.label) video in its Chrome window first."
            case .playerFocus(let provider): return "Focus the video player in the \(provider.label) window, then try Play / Pause again."
            case .keyboardPermission(let provider): return "macOS did not allow TV Remote to send input. Use the \(provider.label) controls in Chrome."
            case .navigation(let provider): return "The \(provider.label) window has no available browser history action in that direction."
            case .playbackCommand(let provider): return "Chrome could not confirm the control request. Check the \(provider.label) window."
            }
        }
    }
}
