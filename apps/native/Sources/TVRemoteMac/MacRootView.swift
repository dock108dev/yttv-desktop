import AppKit
import SwiftUI
import TVRemoteCatalog
import TVRemoteCore
import TVRemoteNetworking
import UniformTypeIdentifiers

@MainActor
public struct MacRootView: View {
    @StateObject private var model: MacModel
    @StateObject private var pairing: PhonePairingServer
    @AppStorage("lastViewingSetupID") private var lastViewingSetupID = ""
    @Environment(\.colorScheme) private var colorScheme
    @State private var page = SidebarPage.remote
    @State private var period: GuidePeriod?
    @State private var provider: Provider?
    @State private var search = ""
    @State private var selection: String?
    @State private var top: ProgramListing?
    @State private var bottom: ProgramListing?
    @State private var setupID: UUID?
    @State private var setupName = ""
    @State private var layoutID: UUID?
    @State private var editLayout: DisplayLayout?
    @State private var panel: SourcePanel?
    @State private var importing = false
    @State private var revoking = false
    @State private var guideTime = Date.now

    public init() {
        let model = MacModel()
        _model = StateObject(wrappedValue: model)
        _pairing = StateObject(wrappedValue: PhonePairingServer { [weak model] request in
            guard let model else {
                return RemoteResponse(id: request.id, snapshot: RemoteSnapshot(guide: [], setups: [], slots: [],
                    bridgeStatus: "Mac session unavailable", guideUpdatedAt: nil), message: "Mac session unavailable.", success: false)
            }
            return await model.handle(request)
        })
    }

    private var palette: RemotePalette { RemotePalette(colorScheme) }

    public var body: some View {
        HStack(spacing: 0) {
            sidebar
            VStack(spacing: 0) {
                switch page {
                case .remote: dashboard
                case .guide: guideView
                case .setups: setupList
                case .layouts: layoutList
                case .phone: phoneView
                }
                if page != .remote, let notice = model.notice {
                    noticeBanner(notice).padding(.horizontal, 25).padding(.bottom, 15)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(palette.canvas)
        .tint(palette.accent)
        .task {
            model.open()
            pairing.open()
            if setupID == nil && top == nil && bottom == nil { restoreDraft() }
            while !Task.isCancelled {
                guideTime = .now
                do { try await Task.sleep(for: .seconds(30)) } catch { break }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            model.refreshDisplays()
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            switch result {
            case .success(let url): Task { await model.installListings(url) }
            case .failure(let error): model.notice = error.localizedDescription
            }
        }
        .sheet(item: $panel) { panel in
            sourceSheet(panel)
        }
        .sheet(item: $editLayout) { layout in
            LayoutEditor(layout: layout, displays: model.displays) { edited in
                if model.saveLayout(edited) {
                    layoutID = edited.id
                    editLayout = nil
                }
            }
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                Image(systemName: "tv")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(palette.accent)
                    .frame(width: 32, height: 32)
                    .background(palette.accent.opacity(0.11), in: RoundedRectangle(cornerRadius: 9))
                    .accessibilityHidden(true)
                Text("TV Remote")
                    .font(.system(size: 14, weight: .semibold))
            }
            .padding(.leading, 11)
            .padding(.bottom, 25)

            ForEach(SidebarPage.allCases) { item in
                Button {
                    page = item
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: item.icon).frame(width: 16)
                        Text(item.title)
                        Spacer(minLength: 0)
                    }
                    .font(.system(size: 13, weight: page == item ? .semibold : .medium))
                    .foregroundStyle(page == item ? palette.accent : .secondary)
                    .padding(.horizontal, 11)
                    .frame(height: 34)
                    .background(page == item ? palette.accent.opacity(0.11) : .clear, in: RoundedRectangle(cornerRadius: 8))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(page == item ? .isSelected : [])
            }

            Spacer()
            VStack(alignment: .leading, spacing: 7) {
                Label(model.connected ? "Chrome ready" : (model.chromeInstalled ? "Permission needed" : "Chrome unavailable"),
                      systemImage: model.connected ? "checkmark.circle.fill" : "exclamationmark.circle")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(model.connected ? palette.accent : Color.secondary)
                    .help(model.chromeStatus)
                if model.chromeInstalled && !model.connected {
                    Button("Allow Window Placement", action: model.requestWindowPlacement)
                        .buttonStyle(.link)
                        .font(.caption)
                }
            }
            .padding(.horizontal, 10)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 21)
        .frame(width: 168)
        .frame(maxHeight: .infinity)
        .background(palette.rail)
        .overlay(alignment: .trailing) { Rectangle().fill(palette.stroke).frame(width: 1) }
    }

    private var dashboard: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 19) {
                dashboardHeader
                if let notice = model.notice {
                    noticeBanner(notice)
                }
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 13) {
                        slotCard(.top).frame(minWidth: 251)
                        slotCard(.bottom).frame(minWidth: 251)
                    }
                    VStack(spacing: 12) {
                        slotCard(.top)
                        slotCard(.bottom)
                    }
                }
                placement
                saveRow
            }
            .frame(maxWidth: 980, alignment: .leading)
            .padding(25)
            .frame(maxWidth: .infinity)
        }
    }

    private var dashboardHeader: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Remote").font(.system(size: 29, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Menu {
                    ForEach(model.setups) { setup in
                        Button {
                            loadDraft(setup)
                        } label: {
                            if setup.id == setupID { Label(setup.name, systemImage: "checkmark") }
                            else { Text(setup.name) }
                        }
                    }
                    if !model.setups.isEmpty { Divider() }
                    Button("New Setup", action: clearDraft)
                } label: {
                    Text(setupName.isEmpty ? "Untitled setup" : setupName)
                        .lineLimit(1)
                }
                .menuStyle(.borderlessButton)
                .frame(maxWidth: 260, alignment: .leading)
                .accessibilityLabel("Choose a saved setup")
            }
            Spacer(minLength: 0)
            if hasOpenSession && !hasMissingSlot {
                Label("Session Open", systemImage: "checkmark.circle.fill")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(palette.accent)
            } else {
                Button {
                    if hasOpenSession { restoreMissingWindows() }
                    else if let draft { Task { await model.startDraft(draft) } }
                } label: {
                    Label(hasOpenSession ? "Restore" : "Start", systemImage: hasOpenSession ? "arrow.clockwise" : "play.fill")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(model.busy || !model.connected || (!hasOpenSession && !canStart))
            }
        }
    }

    private func slotCard(_ position: SlotPosition) -> some View {
        let active = model.slots.first { $0.position == position } ?? SlotState(position: position, phase: .empty)
        let source = position == .top ? top : bottom
        let openAction: (() -> Void)?
        if let source, let url = providerURL(for: source) { openAction = { openChrome(url) } }
        else { openAction = nil }
        return RemoteSlotCard(active: active, source: source, bounds: model.slotBounds[position], busy: model.busy,
            choose: { panel = .choose(position) },
            addLink: { panel = .link(position) },
            clear: { assign(nil, to: position) },
            openInChrome: openAction,
            focus: { Task { await model.run(.focus(position)) } },
            retry: { Task { await model.run(.retry(position)) } },
            playback: { command in Task { await model.runPlayback(command, in: position) } })
    }

    private var placement: some View {
        HStack(spacing: 14) {
            LayoutThumbnail(layout: selectedLayout, displays: model.displays)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text("Placement")
                    .font(.subheadline.weight(.semibold))
                Picker("Placement", selection: $layoutID) {
                    Text("Choose a layout").tag(UUID?.none)
                    ForEach(model.layouts) { Text($0.name).tag(Optional($0.id)) }
                }
                .labelsHidden()
                .frame(maxWidth: 250, alignment: .leading)
                if let layout = selectedLayout {
                    Text(layoutDescription(layout))
                        .font(.caption)
                        .foregroundStyle(layout.resolvedSlots(in: model.displays) == nil ? .orange : .secondary)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 0)
            if let layout = selectedLayout, model.canArrangeActiveWindows {
                Button("Apply") { Task { await model.arrangeActiveWindows(layout) } }
                    .disabled(layout.resolvedSlots(in: model.displays) == nil)
                    .help("Arrange the current Chrome windows using this layout.")
            }
            Menu {
                if let layout = selectedLayout {
                    Button("Edit Layout") { editLayout = layout }
                }
                Button("New Layout", action: newLayout)
            } label: {
                Image(systemName: "ellipsis")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .accessibilityLabel("Layout options")
            .disabled(model.displays.isEmpty || !model.storageWritable)
        }
        .padding(14)
        .background(palette.panel, in: RoundedRectangle(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(palette.stroke) }
    }

    private var saveRow: some View {
        HStack(spacing: 9) {
            TextField("Setup name", text: $setupName)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 205)
                .accessibilityLabel("Setup name")
            Button("Save Setup") { _ = saveDraft() }
                .disabled(draft == nil || setupName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !model.storageWritable)
            Spacer(minLength: 0)
            Button {
                panel = .link(nil)
            } label: {
                Label("Add Link", systemImage: "link.badge.plus")
            }
            .disabled(!model.storageWritable)
        }
    }

    private var visibleGuide: [ProgramListing] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return model.guide.filter { row in
            let currentPeriod = row.period(at: guideTime)
            return (query.isEmpty && period != nil ? currentPeriod == period : currentPeriod != nil)
                && (provider == nil || row.provider == provider) && row.matches(query)
        }
    }

    private var selectedListing: ProgramListing? { visibleGuide.first { $0.id == selection } }

    private var guideView: some View {
        VStack(alignment: .leading, spacing: 13) {
            pageHeading("Guide")
            HStack {
                TextField("Search titles, channels and links", text: $search)
                    .textFieldStyle(.roundedBorder)
                Picker("Service", selection: $provider) {
                    Text("All services").tag(Provider?.none)
                    ForEach(Provider.allCases, id: \.self) { Text($0.label).tag(Optional($0)) }
                }
                .labelsHidden()
                .fixedSize()
                Picker("When", selection: $period) {
                    Text("Any time").tag(GuidePeriod?.none)
                    ForEach(GuidePeriod.allCases) { Text($0.label).tag(Optional($0)) }
                }
                .labelsHidden()
                .fixedSize()
                .disabled(!search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Menu {
                    Button("Refresh Guide") { Task { await model.refreshGuide() } }.disabled(model.refreshing)
                    Button("Import Listings…") { importing = true }
                        .disabled(!model.canImportListings)
                } label: {
                    Image(systemName: "ellipsis.circle").accessibilityLabel("Guide options")
                }
                .fixedSize()
            }
            if visibleGuide.isEmpty {
                ContentUnavailableView(search.isEmpty ? "No matching sources" : "No search results",
                    systemImage: "magnifyingglass",
                    description: Text(search.isEmpty ? model.importStatus : "Search by title, channel or service."))
            } else {
                List(visibleGuide, selection: $selection) { row in
                    GuideSourceRow(row: row, date: guideTime).tag(row.id)
                        .contextMenu {
                            Button("Use in Window 1") { assign(row, to: .top) }
                            Button("Use in Window 2") { assign(row, to: .bottom) }
                            if let target = providerURL(for: row) { Button("Open in Chrome") { openChrome(target) } }
                        }
                }
                .listStyle(.inset)
                .scrollContentBackground(.hidden)
            }
            HStack(spacing: 8) {
                Button("Add Link…") { panel = .link(nil) }.disabled(!model.storageWritable)
                Spacer(minLength: 0)
                if let row = selectedListing, let url = providerURL(for: row) {
                    Button("Open in Chrome") { openChrome(url) }
                }
                Menu("Use in Window") {
                    Button("Window 1") { if let row = selectedListing { assign(row, to: .top) } }
                    Button("Window 2") { if let row = selectedListing { assign(row, to: .bottom) } }
                }
                .fixedSize()
                .disabled(selectedListing == nil)
            }
        }
        .padding(25)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var setupList: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                pageHeading("Saved Setups")
                Spacer()
                Button {
                    clearDraft()
                    page = .remote
                } label: { Label("New Setup", systemImage: "plus") }
            }
            if model.setups.isEmpty {
                ContentUnavailableView("No saved setups", systemImage: "square.stack",
                    description: Text("Choose a source for each window in Remote."))
            } else {
                List(model.setups) { setup in
                    Button {
                        loadDraft(setup)
                        page = .remote
                    } label: {
                        libraryRow(title: setup.name, detail: "\(setup.top.title) · \(setup.bottom.title)",
                                   icon: setup.id == setupID ? "checkmark.circle.fill" : "square.stack")
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button("Delete Setup", role: .destructive) {
                            model.deleteSetup(setup.id)
                            if setupID == setup.id { clearDraft() }
                        }
                    }
                }
                .listStyle(.inset)
                .scrollContentBackground(.hidden)
            }
        }
        .padding(25)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var layoutList: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                pageHeading("Display Layouts")
                Spacer()
                Button(action: newLayout) { Label("New Layout", systemImage: "plus") }
                    .disabled(model.displays.isEmpty || !model.storageWritable)
            }
            if model.layouts.isEmpty {
                ContentUnavailableView("No saved layouts", systemImage: "macwindow.on.rectangle",
                    description: Text("Create a layout to place your two windows."))
            } else {
                List(model.layouts) { layout in
                    Button {
                        editLayout = layout
                    } label: {
                        libraryRow(title: layout.name, detail: layoutDescription(layout), icon: "macwindow.on.rectangle")
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button("Arrange Active Windows") {
                            layoutID = layout.id
                            Task { await model.arrangeActiveWindows(layout) }
                        }
                        .disabled(!model.canArrangeActiveWindows || layout.resolvedSlots(in: model.displays) == nil)
                    }
                }
                .listStyle(.inset)
                .scrollContentBackground(.hidden)
            }
        }
        .padding(25)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var phoneView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                pageHeading("iPhone Remote")
                VStack(alignment: .leading, spacing: 13) {
                    if let name = pairing.pairedDeviceName {
                        Label(name, systemImage: "iphone").font(.headline)
                        Button("Revoke Pairing", role: .destructive) { revoking = true }
                            .confirmationDialog("Revoke this iPhone's access?", isPresented: $revoking) {
                                Button("Revoke Pairing", role: .destructive, action: pairing.revokePairing)
                            }
                    } else if let invitation = pairing.invitation {
                        PairingQRCode(invitation: invitation)
                            .frame(width: 200, height: 200)
                            .accessibilityLabel("Scan this one-time code from the TV Remote iPhone app")
                        Text("Open TV Remote on your iPhone and scan this code on the same local network.")
                        HStack {
                            Button("Copy Invitation") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(invitation, forType: .string)
                            }
                            Button("Cancel", action: pairing.cancelPairing)
                        }
                    } else {
                        Text("Pair an iPhone on the same local network to control this Mac.")
                            .foregroundStyle(.secondary)
                        Button("Pair iPhone", action: pairing.beginPairing).buttonStyle(.borderedProminent)
                    }
                    if let error = pairing.error { Text(error).foregroundStyle(.orange) }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(palette.panel, in: RoundedRectangle(cornerRadius: 12))
                .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(palette.stroke) }
            }
            .padding(25)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func pageHeading(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 29, weight: .semibold))
            .accessibilityAddTraits(.isHeader)
    }

    private func noticeBanner(_ notice: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "info.circle")
                .foregroundStyle(palette.accent)
                .accessibilityHidden(true)
            Text(notice).textSelection(.enabled)
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(palette.accent.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
    }

    private func libraryRow(title: String, detail: String, icon: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).frame(width: 21).foregroundStyle(palette.accent)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private func sourceSheet(_ item: SourcePanel) -> some View {
        switch item {
        case .choose(let position):
            SourceChooser(position: position, listings: model.guide, date: guideTime, canAddLink: model.storageWritable) { row in
                assign(row, to: position)
                panel = nil
            } saveLink: { title, service, url in
                let row = try await model.addProviderLink(title: title, provider: service, url: url)
                assign(row, to: position)
                panel = nil
            } cancel: {
                panel = nil
            }
        case .link(let position):
            ProviderLinkEditor(position: position) { title, service, url, target in
                let row = try await model.addProviderLink(title: title, provider: service, url: url)
                selection = row.id
                if let target { assign(row, to: target) }
                panel = nil
            } cancel: {
                panel = nil
            }
        }
    }

    private var draft: ViewingSetup? {
        guard let top, let bottom, let layoutID else { return nil }
        return ViewingSetup(id: setupID ?? UUID(), name: setupName, top: top, bottom: bottom, layoutID: layoutID)
    }

    private var selectedLayout: DisplayLayout? { model.layouts.first { $0.id == layoutID } }
    private var canStart: Bool { draft != nil && selectedLayout?.resolvedSlots(in: model.displays) != nil && model.storageWritable }
    private var hasOpenSession: Bool { model.slots.contains { $0.canFocus || $0.phase == .unknown } }
    private var hasMissingSlot: Bool { model.slots.contains { $0.canRetry && !$0.canFocus } }

    private func newLayout() {
        guard let display = model.displays.first else { return }
        editLayout = DisplayLayout(name: "", displayID: display.id, displayName: display.name,
                                   region: LayoutRegion(x: 0, y: 0, width: 1, height: 1), arrangement: .sideBySide)
    }

    private func layoutDescription(_ layout: DisplayLayout) -> String {
        guard let windows = layout.resolvedSlots(in: model.displays), let first = windows.first, let last = windows.last else {
            return "Check the saved displays and window sizes."
        }
        let display = first.display.id == last.display.id ? first.display.name : "\(first.display.name) · \(last.display.name)"
        return "\(layout.arrangement.label) · \(display)"
    }

    private func restoreMissingWindows() {
        let positions = model.slots.filter { $0.canRetry && !$0.canFocus }.map(\.position)
        Task {
            for position in positions { await model.run(.retry(position)) }
        }
    }

    private func restoreDraft() {
        if let remembered = model.setups.first(where: { $0.id.uuidString == lastViewingSetupID }) {
            loadDraft(remembered)
        } else if let compatible = model.setups.last(where: { setup in
            model.layouts.first(where: { $0.id == setup.layoutID })?.resolvedSlots(in: model.displays) != nil
        }) {
            loadDraft(compatible)
        } else {
            layoutID = model.layouts.first(where: { $0.resolvedSlots(in: model.displays) != nil })?.id
        }
    }

    private func loadDraft(_ setup: ViewingSetup) {
        setupID = setup.id
        top = setup.top
        bottom = setup.bottom
        setupName = setup.name
        layoutID = setup.layoutID
        lastViewingSetupID = setup.id.uuidString
    }

    private func assign(_ source: ProgramListing?, to position: SlotPosition) {
        if position == .top { top = source } else { bottom = source }
    }

    private func clearDraft() {
        setupID = nil
        top = nil
        bottom = nil
        setupName = ""
        lastViewingSetupID = ""
    }

    private func saveDraft() -> UUID? {
        guard var setup = draft else { return nil }
        if setup.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            setup.name = "\(setup.top.title) / \(setup.bottom.title)".prefix(100).description
        }
        guard model.saveSetup(setup) else { return nil }
        setupID = setup.id
        setupName = setup.name
        lastViewingSetupID = setup.id.uuidString
        return setup.id
    }

    private func providerURL(for listing: ProgramListing) -> URL? {
        if let url = try? MacProviderLinks.target(for: listing, in: model.guide) { return url }
        return switch listing.action {
        case .unresolved where listing.provider == .youtubeTV: GuideCatalog.youtubeLivePage
        case .providerPage(let url): url
        case .primeEvent where listing.isStale(at: .now): GuideCatalog.primeSportsPage
        default: nil
        }
    }

    private func openChrome(_ url: URL) {
        guard let chrome = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.google.Chrome") else {
            model.notice = "Google Chrome is unavailable on this Mac."
            return
        }
        NSWorkspace.shared.open([url], withApplicationAt: chrome, configuration: NSWorkspace.OpenConfiguration())
    }
}

private enum SourcePanel: Identifiable {
    case choose(SlotPosition), link(SlotPosition?)

    var id: String {
        switch self {
        case .choose(let position): "choose-\(position.rawValue)"
        case .link(let position): "link-\(position?.rawValue ?? "guide")"
        }
    }
}

private enum SidebarPage: String, CaseIterable, Identifiable {
    case remote, guide, setups, layouts, phone

    var id: Self { self }

    var title: String {
        switch self {
        case .remote: "Remote"
        case .guide: "Guide"
        case .setups: "Saved Setups"
        case .layouts: "Display Layouts"
        case .phone: "iPhone"
        }
    }

    var icon: String {
        switch self {
        case .remote: "play.rectangle"
        case .guide: "list.bullet"
        case .setups: "square.stack"
        case .layouts: "macwindow.on.rectangle"
        case .phone: "iphone"
        }
    }
}

func windowLabel(_ position: SlotPosition) -> String {
    position == .top ? "Window 1" : "Window 2"
}

func rectSummary(_ rect: DesktopRect) -> String {
    "\(Int(rect.width)) × \(Int(rect.height)) at \(Int(rect.left)), \(Int(rect.top))"
}
