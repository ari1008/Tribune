// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import CoreImage.CIFilterBuiltins

/// A QR code from CoreImage's generator, scaled by a whole number with nearest sampling so every module lands on
/// pixels. The generator's extent includes a one-module quiet zone, so the image is at most `side` pixels across.
nonisolated enum QRCode {
    static func image(_ text: String, side: CGFloat) -> CGImage? {
        let generator = CIFilter.qrCodeGenerator()
        generator.message = Data(text.utf8)
        generator.correctionLevel = "M"
        guard let code = generator.outputImage else { return nil }
        let factor = max(floor(side / code.extent.width), 1)
        let scaled = code.samplingNearest().transformed(by: CGAffineTransform(scaleX: factor, y: factor))
        // Drawn by the processor: the first use of the graphics chip compiles shaders, which froze the page for seconds.
        return CIContext(options: [.useSoftwareRenderer: true]).createCGImage(scaled, from: scaled.extent)
    }
}
