#if os(macOS)
import CoreImage.CIFilterBuiltins
import SwiftUI

public struct PairingQRCode: View {
    private let image: CGImage?

    public init(invitation: String) {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(invitation.utf8)
        filter.correctionLevel = "M"
        let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        image = output.flatMap { CIContext().createCGImage($0, from: $0.extent) }
    }

    public var body: some View {
        if let image {
            Image(decorative: image, scale: 1)
                .resizable()
                .interpolation(.none)
                .scaledToFit()
                .padding(12)
                .background(.white)
                .accessibilityLabel("Pairing QR code")
        }
    }
}
#endif
