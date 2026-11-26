import SwiftUI
import TVRemoteCore

struct RemotePalette {
    let dark: Bool
    init(_ scheme: ColorScheme) { dark = scheme == .dark }

    var canvas: Color { dark ? Color(red: 0.073, green: 0.091, blue: 0.119) : Color(red: 0.954, green: 0.963, blue: 0.970) }
    var rail: Color { dark ? Color(red: 0.055, green: 0.068, blue: 0.089) : Color(red: 0.899, green: 0.928, blue: 0.937) }
    var panel: Color { dark ? Color(red: 0.112, green: 0.137, blue: 0.171) : .white }
    var stroke: Color { dark ? .white.opacity(0.13) : Color(red: 0.811, green: 0.856, blue: 0.880) }
    var accent: Color { dark ? Color(red: 0.431, green: 0.875, blue: 0.760) : Color(red: 0.025, green: 0.405, blue: 0.330) }
}

@MainActor
struct RemoteSlotCard: View {
    let active: SlotState
    let source: ProgramListing?
    let bounds: DesktopRect?
    let busy: Bool
    let choose: () -> Void
    let addLink: () -> Void
    let clear: () -> Void
    let openInChrome: (() -> Void)?
    let focus: () -> Void
    let retry: () -> Void
    let playback: (MacModel.PlaybackCommand) -> Void

    @Environment(\.colorScheme) private var colorScheme

    private var palette: RemotePalette { RemotePalette(colorScheme) }
    private var color: Color {
        switch active.provider ?? source?.provider {
        case .youtubeTV: colorScheme == .dark ? Color(red: 1, green: 0.58, blue: 0.55) : Color(red: 0.68, green: 0.21, blue: 0.21)
        case .youtube: colorScheme == .dark ? Color(red: 1, green: 0.56, blue: 0.55) : Color(red: 0.72, green: 0.10, blue: 0.21)
        case .primeVideo: colorScheme == .dark ? Color(red: 0.49, green: 0.77, blue: 1) : Color(red: 0.13, green: 0.43, blue: 0.71)
        case .netflix: colorScheme == .dark ? Color(red: 1, green: 0.56, blue: 0.70) : Color(red: 0.65, green: 0.13, blue: 0.33)
        case nil: palette.accent
        }
    }

    private var status: String {
        switch active.phase {
        case .empty: source == nil ? "Empty" : "Selected"
        case .attention: "Check Chrome"
        case .failed: "Retry needed"
        case .unknown: "Unavailable"
        default: active.phase.label
        }
    }

    private var statusColor: Color {
        switch active.phase {
        case .ready, .playing: palette.accent
        case .attention, .failed, .unknown: .orange
        default: .secondary
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 8) {
                Text(windowLabel(active.position))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Text(status)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(statusColor)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(statusColor.opacity(0.12), in: Capsule())
                Menu {
                    Button("Choose Source…", action: choose)
                    Button("Add Link…", action: addLink)
                    if let openInChrome { Button("Open in Chrome", action: openInChrome) }
                    if source != nil {
                        Divider()
                        Button("Clear Selection", action: clear)
                    }
                } label: {
                    Image(systemName: "ellipsis").foregroundStyle(.secondary)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .accessibilityLabel("Options for \(windowLabel(active.position))")
                .disabled(busy)
            }

            HStack(alignment: .center, spacing: 12) {
                Image(systemName: providerIcon)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(color)
                    .frame(width: 44, height: 44)
                    .background(color.opacity(0.11), in: RoundedRectangle(cornerRadius: 11))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(active.title ?? source?.title ?? "Choose a source")
                        .font(.system(size: 18, weight: .semibold))
                        .lineLimit(2)
                        .accessibilityAddTraits(.isHeader)
                    if let provider = active.provider ?? source?.provider {
                        Text(provider.label).font(.subheadline.weight(.medium)).foregroundStyle(color)
                    }
                }
                Spacer(minLength: 0)
            }

            if let detail = active.detail, !detail.isEmpty {
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            }
            if let bounds {
                Text(rectSummary(bounds))
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            if let source, let title = active.title, source.title != title || source.provider != active.provider {
                Text("Next setup: \(source.title)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            if active.canFocus, active.provider != nil, active.provider != .youtubeTV {
                HStack(spacing: 6) {
                    Button {
                        playback(.back)
                    } label: {
                        Image(systemName: "chevron.left").frame(width: 13)
                    }
                    .accessibilityLabel("Back")
                    .help("Back in \(windowLabel(active.position))")
                    Button {
                        playback(.playPause)
                    } label: {
                        Label("Play / Pause", systemImage: "playpause.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    Button {
                        playback(.forward)
                    } label: {
                        Image(systemName: "chevron.right").frame(width: 13)
                    }
                    .accessibilityLabel("Forward")
                    .help("Forward in \(windowLabel(active.position))")
                }
                .disabled(busy)
            }

            HStack(spacing: 7) {
                if active.canFocus {
                    Button(action: focus) { Label("Focus", systemImage: "macwindow") }
                }
                if active.canRetry {
                    Button(action: retry) { Label("Retry", systemImage: "arrow.clockwise") }
                }
                if active.phase == .empty {
                    Button(source == nil ? "Choose Source…" : "Change Source…", action: choose)
                    if source == nil { Button("Add Link…", action: addLink) }
                }
            }
            .disabled(busy)
        }
        .controlSize(.small)
        .padding(15)
        .frame(maxWidth: .infinity, minHeight: 175, alignment: .topLeading)
        .background {
            RoundedRectangle(cornerRadius: 13)
                .fill(palette.panel)
                .overlay(alignment: .topLeading) {
                    LinearGradient(colors: [color.opacity(0.035), .clear], startPoint: .topLeading, endPoint: .bottomTrailing)
                        .clipShape(RoundedRectangle(cornerRadius: 13))
                }
        }
        .overlay { RoundedRectangle(cornerRadius: 13).strokeBorder(palette.stroke) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(windowLabel(active.position))
    }

    private var providerIcon: String {
        switch active.provider ?? source?.provider {
        case .youtubeTV: "tv"
        case .primeVideo: "film"
        case .youtube: "play.rectangle"
        case .netflix: "film.stack"
        case nil: "rectangle.on.rectangle"
        }
    }
}

struct LayoutThumbnail: View {
    let layout: DisplayLayout?
    let displays: [DesktopDisplay]
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let palette = RemotePalette(colorScheme)
        ZStack {
            RoundedRectangle(cornerRadius: 7).fill(palette.canvas)
            RoundedRectangle(cornerRadius: 7).strokeBorder(palette.stroke)
            if let slots = layout?.resolvedSlots(in: displays), let first = slots.first,
               slots.allSatisfy({ $0.display.id == first.display.id }) {
                let area = first.display.bounds
                GeometryReader { proxy in
                    ForEach(Array(slots.enumerated()), id: \.offset) { index, slot in
                        let rect = slot.bounds
                        RoundedRectangle(cornerRadius: 2)
                            .fill(palette.accent.opacity(index == 0 ? 0.84 : 0.51))
                            .frame(width: proxy.size.width * rect.width / area.width,
                                   height: proxy.size.height * rect.height / area.height)
                            .offset(x: proxy.size.width * (rect.left - area.left) / area.width,
                                    y: proxy.size.height * (rect.top - area.top) / area.height)
                    }
                }
                .padding(4)
            } else {
                Image(systemName: "macwindow.on.rectangle")
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 69, height: 45)
    }
}

struct GuideSourceRow: View {
    let row: ProgramListing
    let date: Date

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(row.title).font(.headline).lineLimit(2)
                HStack(spacing: 5) {
                    if let channel = row.channel, channel != row.title { Text(channel) }
                    if let start = row.startsAt { Text(start.formatted(date: .omitted, time: .shortened)) }
                    else if let schedule = row.scheduleText { Text(schedule) }
                    if row.isStale(at: date) {
                        Text("Stale").foregroundStyle(.orange)
                    } else if row.matchStatus == .conflicting {
                        Text(row.matchStatus.label).foregroundStyle(.orange)
                    } else {
                        Text(row.source)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
            }
            Spacer(minLength: 6)
            Text(row.provider.label)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.vertical, 4)
        .help("Source observed \(row.observedAt.formatted(date: .abbreviated, time: .shortened)). \(row.matchStatus.label).")
    }
}

struct SourceChooser: View {
    let position: SlotPosition
    let listings: [ProgramListing]
    let date: Date
    let canAddLink: Bool
    let choose: (ProgramListing) -> Void
    let saveLink: (String, Provider, String) async throws -> Void
    let cancel: () -> Void
    @State private var query = ""
    @State private var provider: Provider?
    @State private var selectedID: String?
    @State private var editingLink = false

    private var filtered: [ProgramListing] {
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return listings.filter { row in
            row.period(at: date) != nil && (provider == nil || row.provider == provider) && row.matches(search)
        }
    }

    var body: some View {
        if editingLink {
            ProviderLinkEditor(position: position, specificWindow: true) { title, service, url, _ in
                try await saveLink(title, service, url)
            } cancel: {
                editingLink = false
            }
        } else {
            VStack(alignment: .leading, spacing: 12) {
                Text("Choose a source for \(windowLabel(position))").font(.title2.weight(.semibold))
                HStack {
                    TextField("Search the guide", text: $query).textFieldStyle(.roundedBorder)
                    Picker("Service", selection: $provider) {
                        Text("All services").tag(Provider?.none)
                        ForEach(Provider.allCases, id: \.self) { Text($0.label).tag(Optional($0)) }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                if filtered.isEmpty {
                    ContentUnavailableView("No matching sources", systemImage: "magnifyingglass")
                        .frame(height: 260)
                } else {
                    List(filtered, selection: $selectedID) { row in
                        GuideSourceRow(row: row, date: date).tag(row.id)
                    }
                    .frame(height: 260)
                }
                HStack {
                    Button("Add Link…") { editingLink = true }.disabled(!canAddLink)
                    Spacer()
                    Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
                    Button("Use for \(windowLabel(position))") {
                        if let row = filtered.first(where: { $0.id == selectedID }) { choose(row) }
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!filtered.contains { $0.id == selectedID })
                }
            }
            .padding(21)
            .frame(width: 520)
        }
    }
}

struct ProviderLinkEditor: View {
    let save: (String, Provider, String, SlotPosition?) async throws -> Void
    let cancel: () -> Void
    let specificWindow: Bool
    @State private var title = ""
    @State private var provider = Provider.youtube
    @State private var url = ""
    @State private var target: SlotPosition?
    @State private var saving = false
    @State private var error: String?
    @FocusState private var focusURL: Bool

    init(position: SlotPosition?, specificWindow: Bool = false,
         save: @escaping (String, Provider, String, SlotPosition?) async throws -> Void,
         cancel: @escaping () -> Void) {
        _target = State(initialValue: position)
        self.specificWindow = specificWindow
        self.save = save
        self.cancel = cancel
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text("Add Provider Link").font(.title2.weight(.semibold))
            Form {
                TextField("URL", text: $url, prompt: Text("https://…"))
                    .textFieldStyle(.roundedBorder)
                    .focused($focusURL)
                    .onChange(of: url) { _, newValue in inferProvider(from: newValue) }
                TextField("Title", text: $title).textFieldStyle(.roundedBorder)
                Picker("Service", selection: $provider) {
                    ForEach(Provider.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                if specificWindow, let target {
                    LabeledContent("Assign to", value: windowLabel(target))
                } else {
                    Picker("Assign to", selection: $target) {
                        Text("Guide only").tag(SlotPosition?.none)
                        ForEach(SlotPosition.allCases) { Text(windowLabel($0)).tag(Optional($0)) }
                    }
                }
            }
            if let error { Text(error).font(.callout).foregroundStyle(.orange) }
            HStack {
                Spacer()
                Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
                Button(target == nil ? "Save Link" : "Save and Assign") {
                    saving = true
                    Task {
                        defer { saving = false }
                        do { try await save(title, provider, url, target) }
                        catch { self.error = error.localizedDescription }
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(saving || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                          url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(22)
        .frame(width: 430)
        .onAppear { focusURL = true }
    }

    private func inferProvider(from raw: String) {
        guard let host = URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines))?.host?.lowercased() else { return }
        switch host {
        case "tv.youtube.com": provider = .youtubeTV
        case "www.youtube.com", "m.youtube.com", "youtube.com", "youtu.be": provider = .youtube
        case "www.primevideo.com", "primevideo.com", "www.amazon.com", "amazon.com": provider = .primeVideo
        case "www.netflix.com", "netflix.com": provider = .netflix
        default: break
        }
    }
}
