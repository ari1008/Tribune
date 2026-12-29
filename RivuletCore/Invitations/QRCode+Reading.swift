// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import CoreImage

extension QRCode {
    /// What the codes in a picture say.
    static func texts(in picture: Data) -> [String] {
        guard let image = CIImage(data: picture, options: [.applyOrientationProperty: true]) else { return [] }
        let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh])
        return detector?.features(in: image).compactMap { ($0 as? CIQRCodeFeature)?.messageString } ?? []
    }
}
