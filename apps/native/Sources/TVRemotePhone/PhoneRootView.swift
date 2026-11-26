#if os(iOS)
import SwiftUI
import TVRemoteCore
import TVRemoteNetworking

@MainActor
public struct PhoneRootView: View {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var remote = PhoneRemoteClient()
    @SceneStorage("tvremote.phone.program") private var selectedID = ""
    @State private var selectedListing: ProgramListing?
    @State private var search = ""
    @State private var period: GuidePeriod = .now
    @State private var tab: PhoneTab = .session
    @State private var editingPairing = false

    public init() {}

    public var body: some View {
        Group {
            if remote.paired {
                TabView(selection: $tab) {
                    NavigationStack {
                        List {
                            Section {
                                status
                                if let message = remote.message { Text(message) }
                            }
                            Section(remote.state == .connected ? "Playback slots" : "Last known playback slots") {
                                ForEach(SlotPosition.allCases) { position in
                                    slot(remote.snapshot?.slots.first { $0.position == position }
                                         ?? SlotState(position: position, phase: .unknown))
                                }
                            }
                            providerControls
                        }
                        .navigationTitle("Session")
                        .toolbar { managePairing }
                    }
                    .tabItem { Label("Session", systemImage: "rectangle.stack") }
                    .tag(PhoneTab.session)

                    NavigationStack {
                        guide
                            .navigationTitle("Guide")
                            .searchable(text: $search, prompt: "Programs or channels")
                            .toolbar { managePairing }
                    }
                    .tabItem { Label("Guide", systemImage: "list.bullet.rectangle") }
                    .tag(PhoneTab.guide)

                    NavigationStack {
                        List {
                            if let setups = remote.snapshot?.setups, !setups.isEmpty {
                                ForEach(setups) { setup in
                                    VStack(alignment: .leading, spacing: 8) {
                                        Text(setup.name).font(.headline)
                                        Label(setup.top.title, systemImage: "rectangle.tophalf.filled")
                                        Label(setup.bottom.title, systemImage: "rectangle.bottomhalf.filled")
                                        Button("Start setup", systemImage: "play.fill") {
                                            remote.send(.start(setupID: setup.id))
                                            tab = .session
                                        }
                                        .buttonStyle(.borderedProminent)
                                        .disabled(!canSend)
                                        .accessibilityLabel("Start \(setup.name)")
                                    }
                                    .padding(.vertical, 3)
                                }
                            } else {
                                ContentUnavailableView("No saved setups", systemImage: "rectangle.stack",
                                                       description: Text("Save a viewing setup on the Mac."))
                            }
                        }
                        .navigationTitle("Saved setups")
                        .toolbar { managePairing }
                    }
                    .tabItem { Label("Setups", systemImage: "bookmark") }
                    .tag(PhoneTab.setups)
                }
            } else {
                NavigationStack {
                    PhonePairingForm(remote: remote, manageOnly: false)
                        .navigationTitle("TV Remote")
                }
            }
        }
        .sheet(isPresented: $editingPairing) {
            NavigationStack {
                PhonePairingForm(remote: remote, manageOnly: true)
                    .navigationTitle("Mac connection")
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { editingPairing = false }
                        }
                    }
            }
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active {
                remote.resume()
            } else if phase == .background {
                remote.suspend()
            }
        }
    }

    private var canSend: Bool { remote.state == .connected && !remote.isSending }

    private var managePairing: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button("Mac connection", systemImage: "desktopcomputer") { editingPairing = true }
                .labelStyle(.iconOnly)
        }
    }

    private var status: some View {
        VStack(alignment: .leading, spacing: 6) {
            PhoneNetworkStatus(remote: remote)
            if let bridge = remote.snapshot?.bridgeStatus, remote.state == .connected {
                Text(bridge).font(.caption).foregroundStyle(.secondary)
            }
            if remote.isSending { ProgressView("Sending command…") }
        }
    }

    private func slot(_ item: SlotState) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(item.position.label).font(.headline)
                Spacer()
                Text(item.phase.label)
                    .font(.caption)
                    .foregroundStyle(item.phase == .playing ? Color.green : .secondary)
            }
            if let title = item.title { Text(title).font(.body) }
            if let provider = item.provider {
                Text(provider.label).font(.subheadline).foregroundStyle(.secondary)
            }
            if let detail = item.detail { Text(detail).font(.caption).foregroundStyle(.secondary) }
            if let supported = item.capabilities?.labels, !supported.isEmpty, remote.state == .connected {
                Text("Verified controls: \(supported.joined(separator: ", "))")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if item.canFocus || item.canRetry {
                HStack {
                    if item.canFocus {
                        Button("Focus", systemImage: "macwindow") { remote.send(.focus(item.position)) }
                            .accessibilityLabel("Focus \(item.position.label.lowercased()) slot")
                    }
                    if item.canRetry {
                        Button("Retry", systemImage: "arrow.clockwise") { remote.send(.retry(item.position)) }
                            .accessibilityLabel("Retry \(item.position.label.lowercased()) slot")
                    }
                }
                .buttonStyle(.bordered)
                .disabled(!canSend)
            }
        }
        .padding(.vertical, 2)
        .accessibilityIdentifier("session.slot.\(item.position.rawValue)")
    }

    private var providerControls: some View {
        Section("Provider controls") {
            LabeledContent("YouTube TV", value: "Play, pause, mute and volume on supported players")
            LabeledContent("Prime Video", value: "Watch, sign in and manage audio in the Prime window")
        }
    }

    private var guide: some View {
        GeometryReader { geometry in
            // Keep selection in the root so rotating or resizing cannot change the chosen listing.
            if geometry.size.width >= 650 {
                HStack(spacing: 0) {
                    guideList(showSelection: false)
                    Divider()
                    if let selected {
                        ScrollView {
                            programDetails(selected)
                                .padding(24)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(maxWidth: 325)
                    } else {
                        ContentUnavailableView("Select a program", systemImage: "tv")
                            .frame(maxWidth: 325)
                    }
                }
            } else {
                guideList(showSelection: true)
            }
        }
    }

    private var selected: ProgramListing? {
        guard !selectedID.isEmpty else { return nil }
        return remote.snapshot?.guide.first { $0.id == selectedID } ?? selectedListing
    }

    private func guideList(showSelection: Bool) -> some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let listings = remote.snapshot?.guide.filter {
                $0.period(at: context.date) == period && $0.matches(search)
            } ?? []
            List {
                Section {
                    Picker("Guide period", selection: $period) {
                        ForEach(GuidePeriod.allCases) { option in
                            Text(option.label).tag(option)
                        }
                    }
                    .pickerStyle(.segmented)
                    if let date = remote.snapshot?.guideUpdatedAt {
                        Text("Guide updated \(date.formatted(date: .omitted, time: .shortened))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if remote.state != .connected { PhoneNetworkStatus(remote: remote) }
                }
                if listings.isEmpty {
                    ContentUnavailableView(
                        search.isEmpty ? "No \(period.label.lowercased()) listings" : "No matching listings",
                        systemImage: "magnifyingglass"
                    )
                }
                ForEach(listings) { listing in
                    Button {
                        if selectedID == listing.id {
                            selectedID = ""
                            selectedListing = nil
                        } else {
                            selectedListing = listing
                            selectedID = listing.id
                        }
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(listing.title).font(.headline).foregroundStyle(.primary)
                                Text(listing.channel ?? listing.provider.label)
                                    .font(.subheadline).foregroundStyle(.secondary)
                                if let starts = listing.startsAt, period == .upcoming {
                                    Text(starts.formatted(date: .abbreviated, time: .shortened))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            if listing.id == selectedID {
                                Image(systemName: "checkmark.circle.fill")
                                    .accessibilityLabel("Selected")
                            }
                        }
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if showSelection, let selected {
                    compactSelection(selected)
                }
            }
            .refreshable { remote.send(.snapshot) }
        }
    }

    private func compactSelection(_ listing: ProgramListing) -> some View {
        DisclosureGroup {
            programDetails(listing).padding(.top, 6)
        } label: {
            Text(listing.title).font(.subheadline.weight(.semibold)).lineLimit(2)
        }
        .padding()
        .background(.regularMaterial)
        .accessibilityIdentifier("guide.selectedProgram")
    }

    private func programDetails(_ listing: ProgramListing) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(listing.title).font(.headline)
            Text(listing.provider.label)
            if let channel = listing.channel { Text(channel) }
            if let starts = listing.startsAt {
                Text(starts.formatted(date: .abbreviated, time: .shortened))
            }
            Text(listing.action.label)
            Text(listing.matchStatus.label)
            if listing.isStale(at: .now) { Text("Listing expired").foregroundStyle(.orange) }
            Text(listing.source)
        }
        .font(.footnote)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier("guide.programDetails")
    }
}

private enum PhoneTab: Hashable {
    case session, guide, setups
}

@MainActor
struct PhoneNetworkStatus: View {
    @ObservedObject var remote: PhoneRemoteClient

    var body: some View {
        switch remote.state {
        case .unpaired:
            Label("No Mac paired", systemImage: "desktopcomputer")
        case .discovering:
            ProgressView("Finding Mac on the local network…")
        case .connecting:
            ProgressView("Connecting securely…")
        case .connected:
            Label("Connected to Mac", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
        case .macUnavailable:
            Label("Mac unavailable", systemImage: "wifi.slash")
            Text("Open TV Remote on your Mac and connect both devices to the same network.")
                .font(.caption).foregroundStyle(.secondary)
            Button("Reconnect", action: remote.retryConnection)
        case .permissionRequired:
            Label("Local network permission required", systemImage: "lock.shield")
            Link("Open Settings", destination: URL(string: UIApplication.openSettingsURLString)!)
        case .authenticationFailed:
            Label("Mac could not authenticate", systemImage: "lock.shield")
            Text("If the pairing was revoked, forget this Mac and scan a new invitation.")
                .font(.caption).foregroundStyle(.secondary)
            Button("Reconnect", action: remote.retryConnection)
        case .inactive:
            Label("Disconnected", systemImage: "desktopcomputer")
        }
    }
}
#endif
