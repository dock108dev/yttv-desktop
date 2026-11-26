#if os(iOS)
@preconcurrency import AVFoundation
import SwiftUI
import TVRemoteNetworking

@MainActor
struct PhonePairingForm: View {
    @ObservedObject var remote: PhoneRemoteClient
    let manageOnly: Bool
    @State private var invitation = ""
    @State private var deviceName = ""
    @State private var showScanner = false
    @State private var cameraMessage: String?
    @State private var confirmForget = false

    var body: some View {
        Form {
            Section {
                PhoneNetworkStatus(remote: remote)
                if let message = remote.message { Text(message).font(.footnote) }
            }
            if remote.paired {
                Button("Forget this Mac", role: .destructive) { confirmForget = true }
            } else if !manageOnly {
                Section {
                    TextField("Phone label (optional)", text: $deviceName)
                        .textContentType(.nickname)
                        .autocorrectionDisabled()
                    Button("Scan pairing QR code", systemImage: "qrcode.viewfinder", action: beginScan)
                    if let cameraMessage {
                        Text(cameraMessage).font(.footnote).foregroundStyle(.secondary)
                    }
                    SecureField("Pairing invitation", text: $invitation)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("pairing.invitation")
                    Button("Pair with Mac") { connect(invitation) }
                        .disabled(invitation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                } header: {
                    Text("Pair a Mac")
                } footer: {
                    Text("On the Mac, open TV Remote and choose Pair iPhone.")
                }
            }
        }
        .confirmationDialog("Forget this Mac?", isPresented: $confirmForget, titleVisibility: .visible) {
            Button("Forget this Mac", role: .destructive, action: remote.forget)
        } message: {
            Text("To revoke the pairing on the Mac, use Revoke pairing in TV Remote on the Mac.")
        }
        .sheet(isPresented: $showScanner) {
            NavigationStack {
                ScannerPreview { value in
                    showScanner = false
                    connect(value)
                } onError: {
                    showScanner = false
                    cameraMessage = "Camera unavailable. Paste the invitation from your Mac instead."
                }
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle("Scan pairing QR code")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { showScanner = false }
                    }
                }
            }
        }
    }

    private func connect(_ value: String) {
        remote.pair(invitation: value, deviceName: deviceName)
        invitation = ""
    }

    private func beginScan() {
        Task {
            if await AVCaptureDevice.requestAccess(for: .video) {
                cameraMessage = nil
                showScanner = true
            } else {
                cameraMessage = "Enable camera access in Settings, or paste the invitation from your Mac."
            }
        }
    }
}

@MainActor
private struct ScannerPreview: UIViewControllerRepresentable {
    let onCode: (String) -> Void
    let onError: () -> Void

    func makeUIViewController(context: Context) -> ScanController {
        ScanController(onCode: onCode, onError: onError)
    }

    func updateUIViewController(_ controller: ScanController, context: Context) {}
}

@MainActor
private final class ScanController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    private let onCode: (String) -> Void
    private let onError: () -> Void
    private let capture = ScannerSession()
    private var preview: AVCaptureVideoPreviewLayer?
    private var receivedCode = false

    init(onCode: @escaping (String) -> Void, onError: @escaping () -> Void) {
        self.onCode = onCode
        self.onError = onError
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        let preview = AVCaptureVideoPreviewLayer(session: capture.session)
        preview.videoGravity = .resizeAspectFill
        view.layer.addSublayer(preview)
        self.preview = preview
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        preview?.frame = view.bounds
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        capture.start(delegate: self) { [weak self] in self?.onError() }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        capture.stop()
    }

    nonisolated func metadataOutput(
        _ output: AVCaptureMetadataOutput,
        didOutput metadataObjects: [AVMetadataObject],
        from connection: AVCaptureConnection
    ) {
        guard let value = metadataObjects.compactMap({ ($0 as? AVMetadataMachineReadableCodeObject)?.stringValue })
            .first(where: { $0.hasPrefix("TVR1.") && $0.utf8.count == 85 }) else { return }
        Task { @MainActor [weak self] in
            guard let self, !self.receivedCode else { return }
            self.receivedCode = true
            self.onCode(value)
        }
    }
}

// The capture queue owns session configuration and start/stop. UIKit owns the preview layer.
private final class ScannerSession: @unchecked Sendable {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "tvremote.qr.capture")
    private var configured = false

    func start(delegate: ScanController, onError: @escaping @MainActor @Sendable () -> Void) {
        queue.async {
            if !self.configured {
                guard self.configure(delegate: delegate) else {
                    Task { @MainActor in onError() }
                    return
                }
                self.configured = true
            }
            self.session.startRunning()
        }
    }

    func stop() {
        queue.async { self.session.stopRunning() }
    }

    private func configure(delegate: ScanController) -> Bool {
        guard let camera = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: camera) else { return false }
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        let output = AVCaptureMetadataOutput()
        guard session.canAddInput(input), session.canAddOutput(output) else { return false }
        session.addInput(input)
        session.addOutput(output)
        guard output.availableMetadataObjectTypes.contains(.qr) else { return false }
        output.setMetadataObjectsDelegate(delegate, queue: .main)
        output.metadataObjectTypes = [.qr]
        return true
    }
}
#endif
