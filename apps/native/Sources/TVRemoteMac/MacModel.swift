import AppKit
import Combine
import Darwin
import Foundation
import TVRemoteCatalog
import TVRemoteCore

private struct Preferences: Codable {
    var schemaVersion = 1
    var setups: [ViewingSetup] = []
    var layouts: [DisplayLayout] = []
    var providerLinks: [ProgramListing]?
}

struct MacRemoteFailure: LocalizedError {
    let errorDescription: String?

    init(_ description: String) {
        errorDescription = description
    }
}

enum MacStorage {
    static func directory() -> URL {
        URL.applicationSupportDirectory.appending(path: "TV Remote", directoryHint: .notDirectory)
    }

    static func prepare(_ directory: URL) throws {
        let manager = FileManager.default
        try manager.createDirectory(at: directory, withIntermediateDirectories: true,
                                    attributes: [.posixPermissions: 0o700])
        var info = stat()
        let path = directory.path(percentEncoded: false)
        let directoryPath = path.hasSuffix("/") && path.count > 1 ? String(path.dropLast()) : path
        guard lstat(directoryPath, &info) == 0, (info.st_mode & S_IFMT) == S_IFDIR,
              info.st_uid == getuid(), chmod(directoryPath, 0o700) == 0 else {
            throw MacRemoteFailure("The private TV Remote application support directory is unavailable.")
        }
    }
}

@MainActor
final class MacModel: ObservableObject {
    enum PlaybackCommand {
        case playPause, back, forward
    }

    @Published private(set) var guide: [ProgramListing] = []
    @Published private(set) var guideUpdatedAt: Date?
    @Published private(set) var importStatus = "Checking supplemental listings"
    @Published private(set) var chromeStatus = "Checking Chrome and window placement"
    @Published private(set) var connected = false
    @Published private(set) var chromeInstalled = false
    @Published private(set) var slots: [SlotState] = SlotPosition.allCases.map { SlotState(position: $0, phase: .empty) }
    @Published private(set) var displays: [DesktopDisplay] = []
    @Published private(set) var slotBounds: [SlotPosition: DesktopRect] = [:]
    @Published private(set) var setups: [ViewingSetup] = []
    @Published private(set) var layouts: [DisplayLayout] = []
    @Published private(set) var busy = false
    @Published private(set) var refreshing = false
    @Published private(set) var storageWritable = true
    @Published private(set) var canImportListings = false
    @Published var notice: String?

    private struct CommandResult {
        let action: RemoteAction
        let success: Bool
        let message: String?
    }

    private struct SessionSlot {
        let listing: ProgramListing
        let destination: URL
        var bounds: DesktopRect
        var window: MacBrowser.Window?
        var failure: String?
    }

    private let directory: URL
    private let browser = MacBrowser()
    private let catalog: GuideCatalog
    private var providerLinks: [ProgramListing] = []
    private var session: [SlotPosition: SessionSlot] = [:]
    private var opening: SlotPosition?
    private var guideRefresh: Task<Void, Never>?
    private var timer: Task<Void, Never>?
    private var launched = false
    private var completed: [UUID: CommandResult] = [:]
    private var completedOrder: [UUID] = []
    private var inFlight: (request: RemoteRequest, task: Task<CommandResult, Never>)?

    init(directory: URL = MacStorage.directory()) {
        self.directory = directory
        catalog = GuideCatalog(importURL: directory.appending(path: "guide-import.json"))
    }

    var canArrangeActiveWindows: Bool {
        connected && !busy && slotBounds.count == SlotPosition.allCases.count
    }

    func open() {
        guard !launched else { return }
        launched = true
        refreshDisplays()
        do {
            try MacStorage.prepare(directory)
            canImportListings = true
            loadPreferences()
        } catch {
            storageWritable = false
            notice = error.localizedDescription
        }
        updateWindowState()
        timer = Task { [weak self] in
            await self?.refreshGuide()
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(2)) } catch { break }
                self?.updateWindowState()
            }
        }
    }

    func refreshDisplays() {
        displays = NSScreen.screens.compactMap { screen in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
            let global = CGDisplayBounds(number.uint32Value)
            let visible = screen.visibleFrame
            let frame = screen.frame
            let bounds = DesktopRect(left: global.minX, top: global.minY, width: global.width, height: global.height)
            let work = DesktopRect(left: global.minX + visible.minX - frame.minX,
                                   top: global.minY + frame.maxY - visible.maxY, width: visible.width, height: visible.height)
            return DesktopDisplay(id: number.stringValue, name: screen.localizedName, bounds: bounds, workArea: work)
        }
    }

    func requestWindowPlacement() {
        browser.requestAccessibility()
        updateWindowState()
    }

    func refreshGuide() async {
        guard canImportListings else {
            guide = MacProviderLinks.builtInListings
            importStatus = "The private listings directory is unavailable."
            return
        }
        if let guideRefresh { await guideRefresh.value; return }
        refreshing = true
        let task = Task { [weak self] in
            guard let self else { return }
            let result = await self.catalog.refresh(nativeYoutube: [])
            self.guide = MacProviderLinks.builtInListings + self.providerLinks + result.listings
            self.importStatus = result.importStatus
            self.guideUpdatedAt = .now
        }
        guideRefresh = task
        await task.value
        refreshing = false
        guideRefresh = nil
    }

    func addProviderLink(title: String, provider: Provider, url: String) async throws -> ProgramListing {
        let listing = try MacProviderLinks.makeListing(title: title, provider: provider, rawURL: url)
        guard save(setups: setups, layouts: layouts, links: providerLinks + [listing]) else {
            throw MacRemoteFailure(notice ?? "Could not save the provider link.")
        }
        await refreshGuide()
        return listing
    }

    func installListings(_ url: URL) async {
        guard canImportListings else {
            notice = "The private listings directory is unavailable."
            return
        }
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        do {
            try await catalog.installImport(from: url)
            await refreshGuide()
            notice = "Listings imported."
        } catch { notice = error.localizedDescription }
    }

    func saveSetup(_ setup: ViewingSetup) -> Bool {
        let name = setup.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 100, layouts.contains(where: { $0.id == setup.layoutID }) else {
            notice = "Enter a setup name and choose a saved layout."
            return false
        }
        var edited = setup
        edited.name = name
        var next = setups
        if let index = next.firstIndex(where: { $0.id == edited.id }) { next[index] = edited }
        else { next.append(edited) }
        return save(setups: next, layouts: layouts)
    }

    func deleteSetup(_ id: UUID) {
        _ = save(setups: setups.filter { $0.id != id }, layouts: layouts)
    }

    func saveLayout(_ layout: DisplayLayout) -> Bool {
        let name = layout.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 100, layout.isValid else {
            notice = "Name the layout and keep each position inside its display."
            return false
        }
        var edited = layout
        edited.name = name
        var next = layouts
        if let index = next.firstIndex(where: { $0.id == edited.id }) { next[index] = edited }
        else { next.append(edited) }
        return save(setups: setups, layouts: next)
    }

    private func loadPreferences() {
        let url = directory.appending(path: "preferences-v1.json")
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else { return }
        do {
            let data = try Data(contentsOf: url)
            let preferences = try JSONDecoder().decode(Preferences.self, from: data)
            guard preferences.schemaVersion == 1,
                  Set(preferences.setups.map(\.id)).count == preferences.setups.count,
                  Set(preferences.layouts.map(\.id)).count == preferences.layouts.count,
                  Set((preferences.providerLinks ?? []).map(\.id)).count == (preferences.providerLinks ?? []).count,
                  preferences.layouts.allSatisfy(\.isValid),
                  preferences.setups.allSatisfy({ setup in preferences.layouts.contains { $0.id == setup.layoutID } }) else {
                throw MacRemoteFailure("Invalid preferences")
            }
            setups = preferences.setups
            layouts = preferences.layouts
            providerLinks = preferences.providerLinks ?? []
        } catch {
            storageWritable = false
            notice = "Saved preferences could not be read. The existing file has been preserved."
        }
    }

    private func save(setups: [ViewingSetup], layouts: [DisplayLayout], links: [ProgramListing]? = nil) -> Bool {
        guard storageWritable else { notice = "Saved preferences are read-only."; return false }
        do {
            let nextLinks = links ?? providerLinks
            let data = try JSONEncoder().encode(Preferences(setups: setups, layouts: layouts, providerLinks: nextLinks))
            try data.write(to: directory.appending(path: "preferences-v1.json"), options: .atomic)
            self.setups = setups
            self.layouts = layouts
            providerLinks = nextLinks
            return true
        } catch { notice = "Could not save preferences. \(error.localizedDescription)"; return false }
    }

    private func updateWindowState() {
        chromeInstalled = browser.isChromeInstalled
        connected = chromeInstalled && browser.hasAccessibility
        chromeStatus = connected ? "Chrome window placement ready"
            : chromeInstalled ? "Window placement permission needed" : "Google Chrome is unavailable"

        var measured: [SlotPosition: DesktopRect] = [:]
        slots = SlotPosition.allCases.map { position in
            guard let slot = session[position] else { return SlotState(position: position, phase: .empty) }
            let provider = slot.listing.provider
            let phase: SlotPhase
            let detail: String?
            var canFocus = false
            var canRetry = false
            if opening == position {
                phase = .opening
                detail = nil
            } else if let window = slot.window {
                switch browser.status(of: window) {
                case .open(let bounds):
                    measured[position] = bounds
                    switch provider {
                    case .youtubeTV:
                        phase = .attention
                        detail = "Use YouTube TV’s native controls to watch."
                    case .primeVideo:
                        phase = window.primePlayWasRequested ? .ready : .attention
                        detail = window.primePlayWasRequested ? "Play requested in Prime Video. Check the Chrome window for playback."
                            : "Use Play / Pause to start the title. Finish any sign-in in Chrome."
                    case .youtube, .netflix:
                        phase = .ready
                        detail = MacProviderLinks.playbackIdentity(slot.destination, provider: provider) == nil
                            ? "Choose a title or video in Chrome."
                            : "Open in Chrome. Use Play / Pause once the player is available."
                    }
                    canFocus = connected
                    canRetry = connected
                case .closed:
                    phase = .closed
                    detail = nil
                    canRetry = connected
                case .unavailable:
                    phase = .unknown
                    detail = "The window could not be verified. Check Chrome and window placement permission."
                }
            } else {
                phase = slot.failure == nil && busy ? .opening : .failed
                detail = slot.failure
                canRetry = connected
            }
            return SlotState(position: position, title: slot.listing.title, provider: provider, phase: phase,
                             detail: detail, canFocus: canFocus, canRetry: canRetry)
        }
        slotBounds = measured
    }

    private var remoteSnapshot: RemoteSnapshot {
        // Already installed phone builds only decode the original provider values.
        let compatibleProviders: Set<Provider> = [.youtubeTV, .primeVideo]
        let companionGuide = guide.filter { compatibleProviders.contains($0.provider) }
        let companionSetups = setups.filter { compatibleProviders.contains($0.top.provider) && compatibleProviders.contains($0.bottom.provider) }
        let companionSlots = slots.map { slot in
            guard let provider = slot.provider, !compatibleProviders.contains(provider) else { return slot }
            return SlotState(position: slot.position, title: slot.title, phase: slot.phase, detail: "Use TV Remote on the Mac for \(provider.label).")
        }
        return RemoteSnapshot(guide: companionGuide, setups: companionSetups, slots: companionSlots,
                              bridgeStatus: chromeStatus, guideUpdatedAt: guideUpdatedAt)
    }

    func handle(_ request: RemoteRequest) async -> RemoteResponse {
        if request.action == .snapshot {
            return RemoteResponse(id: request.id, snapshot: remoteSnapshot)
        }
        if let previous = completed[request.id] {
            guard previous.action == request.action else { return response(request, error: "This command ID is already in use.") }
            return RemoteResponse(id: request.id, snapshot: remoteSnapshot, message: previous.message, success: previous.success)
        }
        if let inFlight {
            guard inFlight.request == request else { return response(request, error: "A session action is already in progress.") }
            let duplicate = await inFlight.task.value
            return RemoteResponse(id: request.id, snapshot: remoteSnapshot, message: duplicate.message, success: duplicate.success)
        }
        guard !busy else { return response(request, error: "A session action is already in progress.") }
        busy = true
        let task = Task { await execute(request) }
        inFlight = (request, task)
        let result = await task.value
        completed[request.id] = result
        completedOrder.append(request.id)
        if completedOrder.count > 64 { completed.removeValue(forKey: completedOrder.removeFirst()) }
        inFlight = nil
        busy = false
        return RemoteResponse(id: request.id, snapshot: remoteSnapshot, message: result.message, success: result.success)
    }

    func run(_ action: RemoteAction) async {
        let reply = await handle(RemoteRequest(action: action))
        notice = reply.message
    }

    func startDraft(_ setup: ViewingSetup) async {
        guard !busy else {
            notice = "A session action is already in progress."
            return
        }
        updateWindowState()
        guard connected else { notice = chromeStatus; return }
        busy = true
        defer {
            busy = false
            updateWindowState()
        }
        do { notice = try await start(setup) }
        catch { notice = error.localizedDescription }
    }

    func runPlayback(_ command: PlaybackCommand, in position: SlotPosition) async {
        guard !busy, connected, let slot = session[position], slot.listing.provider != .youtubeTV,
              let window = slot.window else {
            notice = "Open a supported window before using its playback controls."
            return
        }
        let provider = slot.listing.provider
        busy = true
        defer {
            busy = false
            updateWindowState()
        }
        do {
            switch command {
            case .playPause:
                if provider != .primeVideo {
                    try await browser.togglePlayback(window, provider: provider, destination: slot.destination)
                    notice = "Play / Pause sent to \(provider.label)."
                } else if window.primePlayWasRequested {
                    try await browser.togglePrimePlayback(window, titleURL: slot.destination)
                    notice = "Play / Pause sent to Prime Video."
                } else if case .requested = try await browser.playPrime(window, titleURL: slot.destination) {
                    notice = "Play requested in Prime Video."
                } else {
                    throw MacRemoteFailure("Open the saved Prime title or use the playback controls in Chrome.")
                }
            case .back, .forward:
                if provider == .primeVideo {
                    try await browser.navigatePrime(window, direction: command == .back ? .back : .forward,
                                                    titleURL: slot.destination)
                } else {
                    try await browser.navigate(window, direction: command == .back ? .back : .forward,
                                               provider: provider, destination: slot.destination)
                }
                notice = "\(command == .back ? "Back" : "Forward") sent to \(provider.label)."
            }
        } catch { notice = error.localizedDescription }
    }

    func arrangeActiveWindows(_ layout: DisplayLayout) async {
        guard canArrangeActiveWindows else {
            notice = "Both viewing windows must be open and verified before arranging them."
            return
        }
        busy = true
        defer {
            busy = false
            updateWindowState()
        }
        do {
            let placement = try resolvedBounds(for: layout)
            let windows = try SlotPosition.allCases.map { position in
                guard let window = session[position]?.window, let previous = browser.bounds(of: window),
                      let target = placement[position] else {
                    throw MacRemoteFailure("Both viewing windows must be open and verified before arranging them.")
                }
                return (position, window, previous, target)
            }
            var attempted: [(MacBrowser.Window, DesktopRect)] = []
            do {
                for (_, window, previous, target) in windows {
                    attempted.append((window, previous))
                    try await browser.place(window, bounds: target)
                }
            } catch {
                var restoreFailed = false
                for (window, previous) in attempted.reversed() {
                    do { try await browser.place(window, bounds: previous) }
                    catch { restoreFailed = true }
                }
                if restoreFailed {
                    throw MacRemoteFailure("\(error.localizedDescription) Check the displayed bounds before trying again.")
                }
                throw error
            }
            for (position, _, _, target) in windows { session[position]?.bounds = target }
            notice = "Both windows were arranged."
        } catch { notice = error.localizedDescription }
    }

    private func response(_ request: RemoteRequest, error: String) -> RemoteResponse {
        RemoteResponse(id: request.id, snapshot: remoteSnapshot, message: error, success: false)
    }

    private func execute(_ request: RemoteRequest) async -> CommandResult {
        do {
            updateWindowState()
            guard connected else { throw MacRemoteFailure(chromeStatus) }
            let message: String?
            switch request.action {
            case .snapshot: message = nil
            case .focus(let position):
                guard let window = session[position]?.window else {
                    throw MacRemoteFailure("This slot has no owned Chrome window.")
                }
                try browser.focus(window)
                message = "Opened the slot’s Chrome window."
            case .retry(let position):
                try await retry(position)
                message = "The slot is open in Chrome."
            case .start(let setupID):
                guard let setup = setups.first(where: { $0.id == setupID }) else {
                    throw MacRemoteFailure("This setup was removed from the Mac.")
                }
                message = try await start(setup)
            }
            updateWindowState()
            return CommandResult(action: request.action, success: true, message: message)
        } catch {
            updateWindowState()
            return CommandResult(action: request.action, success: false, message: error.localizedDescription)
        }
    }

    private func start(_ setup: ViewingSetup) async throws -> String {
        guard !session.values.contains(where: { slot in
            if let window = slot.window {
                if case .closed = browser.status(of: window) { return false }
                return true
            }
            return false
        }) else {
            throw MacRemoteFailure("Close the current viewing windows before starting a different session. Use Focus or Retry for the current slots.")
        }
        guard let layout = layouts.first(where: { $0.id == setup.layoutID }) else {
            throw MacRemoteFailure("Choose a saved display layout.")
        }
        let placement = try resolvedBounds(for: layout)
        guard let topBounds = placement[.top], let bottomBounds = placement[.bottom] else {
            throw MacRemoteFailure("Could not place both windows in the selected layout.")
        }
        await refreshGuide()
        session = [
            .top: try SessionSlot(listing: setup.top, destination: MacProviderLinks.target(for: setup.top, in: guide), bounds: topBounds),
            .bottom: try SessionSlot(listing: setup.bottom, destination: MacProviderLinks.target(for: setup.bottom, in: guide), bounds: bottomBounds)
        ]
        var failures: [String] = []
        for position in SlotPosition.allCases {
            do { try await launch(position) }
            catch { failures.append(error.localizedDescription) }
        }
        if !failures.isEmpty { throw MacRemoteFailure(failures.joined(separator: " ")) }

        var startNotes: [String] = []
        for position in SlotPosition.allCases {
            guard let slot = session[position], slot.listing.provider == .primeVideo, let window = slot.window else { continue }
            do {
                switch try await browser.playPrime(window, titleURL: slot.destination) {
                case .requested: startNotes.append("Play requested in Prime Video.")
                case .notOnTitlePage: startNotes.append("Use Prime Video’s native controls to start the title.")
                }
            } catch {
                startNotes.append(error.localizedDescription)
            }
        }
        return (["Both windows are open."] + startNotes).joined(separator: " ")
    }

    private func retry(_ position: SlotPosition) async throws {
        guard let slot = session[position] else { throw MacRemoteFailure("Start a viewing setup first.") }
        if let window = slot.window {
            switch browser.status(of: window) {
            case .open:
                try browser.focus(window)
                return
            case .unavailable:
                throw MacRemoteFailure("This window’s identity could not be verified. Check Chrome before retrying.")
            case .closed:
                session[position]?.window = nil
            }
        }
        await refreshGuide()
        guard try MacProviderLinks.target(for: slot.listing, in: guide) == slot.destination else {
            throw MacRemoteFailure("The provider link changed. Select the updated listing in a new setup.")
        }
        try await launch(position)
    }

    private func launch(_ position: SlotPosition) async throws {
        guard let slot = session[position] else { return }
        opening = position
        session[position]?.failure = nil
        updateWindowState()
        defer { opening = nil }
        do {
            session[position]?.window = try await browser.open(slot.destination, bounds: slot.bounds)
        } catch {
            session[position]?.failure = error.localizedDescription
            throw error
        }
    }

    private func resolvedBounds(for layout: DisplayLayout) throws -> [SlotPosition: DesktopRect] {
        refreshDisplays()
        guard let bounds = layout.resolvedSlots(in: displays)?.map(\.bounds), bounds.count == 2 else {
            throw MacRemoteFailure("Choose connected displays and allow enough room for both windows.")
        }
        return [.top: bounds[0], .bottom: bounds[1]]
    }

    deinit { timer?.cancel() }
}
