import SwiftUI
import TVRemoteCore

struct LayoutEditor: View {
    @State var layout: DisplayLayout
    let displays: [DesktopDisplay]
    let save: (DisplayLayout) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var windowIndex = 0

    private var resolved: [ResolvedDisplaySlot]? { layout.resolvedSlots(in: displays) }
    private var name: String { layout.name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Display Layout").font(.title2.bold())
                    LabeledContent("Name") {
                        TextField("Layout name", text: $layout.name)
                            .textFieldStyle(.roundedBorder)
                    }
                    Picker("Arrangement", selection: Binding(get: { layout.arrangement }, set: setArrangement)) {
                        ForEach(LayoutArrangement.allCases, id: \.self) { arrangement in
                            Text(arrangement.label).tag(arrangement)
                        }
                    }
                    .pickerStyle(.segmented)

                    if layout.arrangement == .custom {
                        customEditor
                    } else {
                        groupedEditor
                    }
                    if let resolved {
                        ForEach(resolved.indices, id: \.self) { index in
                            let slot = resolved[index]
                            Text("Window \(index + 1) · \(slot.display.name) · \(rectSummary(slot.bounds))")
                                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    } else {
                        Text(validationMessage).font(.caption).foregroundStyle(.orange)
                    }
                }
                .padding(20)
            }
            .frame(maxHeight: 463)

            Divider()
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { save(layout) }.keyboardShortcut(.defaultAction)
                    .disabled(!layout.isValid || resolved == nil || name.isEmpty || name.count > 100)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .frame(width: 500)
    }

    private var groupedEditor: some View {
        let display = layout.display(in: displays)
        return VStack(alignment: .leading, spacing: 10) {
            displayPicker(selected: display, disconnectedName: layout.displayName) { chosen in
                layout.displayID = chosen.id
                layout.displayName = chosen.name
            }
            if let display { placementEditor($layout.region, on: display) }
        }
    }

    @ViewBuilder
    private var customEditor: some View {
        if layout.customSlots.count == 2 {
            Picker("Window", selection: $windowIndex) {
                Text("Window 1").tag(0)
                Text("Window 2").tag(1)
            }
            .pickerStyle(.segmented)
            let placement = layout.customSlots[windowIndex]
            let display = placement.display(in: displays)
            displayPicker(selected: display, disconnectedName: placement.displayName) { chosen in
                layout.customSlots[windowIndex].displayID = chosen.id
                layout.customSlots[windowIndex].displayName = chosen.name
            }
            if let display {
                placementEditor($layout.customSlots[windowIndex].region, on: display)
                    .id(windowIndex)
            }
        }
    }

    private func setArrangement(_ arrangement: LayoutArrangement) {
        if arrangement == .custom && layout.customSlots.count != 2 {
            layout.customSlots = layout.suggestedCustomSlots(in: displays)
        }
        layout.arrangement = arrangement
    }

    private func displayPicker(
        selected: DesktopDisplay?, disconnectedName: String, choose: @escaping (DesktopDisplay) -> Void
    ) -> some View {
        Picker("Display", selection: Binding(get: { selected?.id ?? "" }, set: { id in
            if let display = displays.first(where: { $0.id == id }) { choose(display) }
        })) {
            if selected == nil {
                Text(disconnectedName.isEmpty ? "Choose a display" : "\(disconnectedName) (unavailable)").tag("")
            }
            ForEach(displays) { Text($0.name).tag($0.id) }
        }
    }

    private func placementEditor(_ region: Binding<LayoutRegion>, on display: DesktopDisplay) -> some View {
        let windows = previewWindows(on: display)
        return VStack(alignment: .leading, spacing: 9) {
            LayoutCanvas(display: display, region: region, windows: windows)
                .id(display.id)
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 7) {
                GridRow {
                    measure("Left", region.x)
                    measure("Top", region.y)
                }
                GridRow {
                    measure("Width", region.width)
                    measure("Height", region.height)
                }
            }
        }
    }

    private func measure(_ label: String, _ binding: Binding<Double>) -> some View {
        LabeledContent(label) {
            TextField(label, value: binding, format: .percent.precision(.fractionLength(0...2)))
                .textFieldStyle(.roundedBorder)
                .frame(minWidth: 76)
        }
    }

    private func previewWindows(on display: DesktopDisplay) -> [LayoutPreviewWindow] {
        if layout.arrangement == .custom {
            return layout.customSlots.enumerated().compactMap { index, slot in
                guard slot.display(in: displays)?.id == display.id,
                      let bounds = slot.region.usableArea(on: display) else { return nil }
                return LayoutPreviewWindow(id: index, bounds: bounds)
            }
        }
        return (resolved ?? []).enumerated().compactMap { index, slot in
            slot.display.id == display.id ? LayoutPreviewWindow(id: index, bounds: slot.bounds) : nil
        }
    }

    private var validationMessage: String {
        if !layout.isValid { return "Keep each area inside the display." }
        let missingDisplay = layout.arrangement == .custom
            ? layout.customSlots.contains { $0.display(in: displays) == nil }
            : layout.display(in: displays) == nil
        return missingDisplay ? "Choose an available display for each window." : "Give both windows more room in the usable display area."
    }
}

private struct LayoutPreviewWindow: Identifiable {
    let id: Int
    let bounds: DesktopRect
}

/// The outline edits physical-display fractions; filled windows show the usable bounds.
private struct LayoutCanvas: View {
    let display: DesktopDisplay
    @Binding var region: LayoutRegion
    let windows: [LayoutPreviewWindow]
    @State private var drag: Drag?
    @State private var drawingArea = false

    private enum Drag {
        case draw
        case move(LayoutRegion)
        case resize(LayoutRegion)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { proxy in
                let scale = min(proxy.size.width / display.bounds.width, proxy.size.height / display.bounds.height)
                let size = CGSize(width: display.bounds.width * scale, height: display.bounds.height * scale)
                if size.width > 0 && size.height > 0 {
                    canvas(size: size).position(x: proxy.size.width / 2, y: proxy.size.height / 2)
                }
            }
            .frame(height: 190)
            .accessibilityHidden(true)
            HStack {
                Text(drawingArea ? "Drag on the display to draw the area." : "Drag inside the outline to move it. Drag the corner to resize.")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(drawingArea ? "Cancel Drawing" : "Draw Area") { drawingArea.toggle() }
                    .controlSize(.small)
            }
        }
    }

    private func canvas(size: CGSize) -> some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 6).fill(.quaternary)
            let work = frame(for: display.workArea, size: size)
            Rectangle().fill(.background)
                .frame(width: work.width, height: work.height)
                .offset(x: work.minX, y: work.minY)
            ForEach(windows) { window in
                let rect = frame(for: window.bounds, size: size)
                RoundedRectangle(cornerRadius: 3)
                    .fill(.tint.opacity(window.id == 0 ? 0.30 : 0.19))
                    .overlay { Text("\(window.id + 1)").font(.caption.weight(.semibold)) }
                    .frame(width: rect.width, height: rect.height)
                    .offset(x: rect.minX, y: rect.minY)
            }
            if region.isValid {
                let selection = frame(for: region, size: size)
                Rectangle().strokeBorder(.tint, lineWidth: 1.5)
                    .frame(width: selection.width, height: selection.height)
                    .offset(x: selection.minX, y: selection.minY)
                Circle().fill(.tint).overlay { Circle().strokeBorder(.background, lineWidth: 1) }
                    .frame(width: 11, height: 11)
                    .position(resizeHandle(for: selection, size: size))
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(.quaternary) }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 3)
            .onChanged { value in
                let action = drag ?? startDrag(at: value.startLocation, size: size)
                drag = action
                update(action, value: value, size: size)
            }
            .onEnded { _ in
                drag = nil
                drawingArea = false
            })
    }

    private func startDrag(at point: CGPoint, size: CGSize) -> Drag {
        guard !drawingArea, region.isValid else { return .draw }
        let selection = frame(for: region, size: size)
        let handle = resizeHandle(for: selection, size: size)
        if hypot(point.x - handle.x, point.y - handle.y) <= 10 { return .resize(region) }
        return selection.contains(point) ? .move(region) : .draw
    }

    private func update(_ action: Drag, value: DragGesture.Value, size: CGSize) {
        let minimum = 0.005
        let x = clamp(value.location.x / size.width)
        let y = clamp(value.location.y / size.height)
        let dx = value.translation.width / size.width
        let dy = value.translation.height / size.height
        switch action {
        case .draw:
            let startX = clamp(value.startLocation.x / size.width)
            let startY = clamp(value.startLocation.y / size.height)
            let left = min(x, startX), top = min(y, startY)
            let width = abs(x - startX), height = abs(y - startY)
            if width >= minimum && height >= minimum {
                region = LayoutRegion(x: left, y: top, width: width, height: height)
            }
        case .move(var initial):
            initial.x = min(clamp(initial.x + dx), max(0, 1 - initial.width))
            initial.y = min(clamp(initial.y + dy), max(0, 1 - initial.height))
            region = initial
        case .resize(var initial):
            initial.width = min(max(minimum, initial.width + dx), 1 - initial.x)
            initial.height = min(max(minimum, initial.height + dy), 1 - initial.y)
            region = initial
        }
    }

    private func frame(for rect: DesktopRect, size: CGSize) -> CGRect {
        let bounds = display.bounds
        return frame(for: LayoutRegion(x: (rect.left - bounds.left) / bounds.width,
            y: (rect.top - bounds.top) / bounds.height, width: rect.width / bounds.width,
            height: rect.height / bounds.height), size: size)
    }

    private func frame(for region: LayoutRegion, size: CGSize) -> CGRect {
        CGRect(x: size.width * region.x, y: size.height * region.y,
            width: size.width * region.width, height: size.height * region.height)
    }

    private func resizeHandle(for rect: CGRect, size: CGSize) -> CGPoint {
        CGPoint(x: min(size.width - 6, rect.maxX), y: min(size.height - 6, rect.maxY))
    }

    private func clamp(_ value: Double) -> Double { min(max(0, value), 1) }
}
