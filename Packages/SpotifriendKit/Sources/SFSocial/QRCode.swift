import Foundation
import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins

/// QR codes for invite links (CoreImage, no dependencies).
public enum QRCode {
    /// A crisp QR code: dark modules in `foreground`, transparent background, scaled up without blurring.
    /// Medium error correction keeps it scannable from a screen at an angle without bloating the grid.
    public static func image(for string: String, scale: CGFloat = 12,
                             foreground: CIColor = CIColor(red: 0.11, green: 0.10, blue: 0.09)) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(string.utf8)
        filter.correctionLevel = "M"
        guard var output = filter.outputImage else { return nil }
        // Black modules → foreground, white → clear.
        let colorize = CIFilter.falseColor()
        colorize.inputImage = output
        colorize.color0 = foreground
        colorize.color1 = CIColor(red: 1, green: 1, blue: 1, alpha: 0)
        output = colorize.outputImage ?? output
        output = output.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        return CIContext(options: [.useSoftwareRenderer: false]).createCGImage(output, from: output.extent)
    }
}
