// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import AVFoundation
import SwiftUI
import Vision
import VisionKit

/// The camera, reading QR codes. Says why when there is none to use.
struct IOSQRScanner: View {
    let found: (String) -> Void
    @State private var mayUseCamera: Bool?
    @Environment(\.openURL) private var openURL

    var body: some View {
        Group {
            if !DataScannerViewController.isSupported {
                ContentUnavailableView("This device can't scan codes.", systemImage: "qrcode.viewfinder")
            } else if mayUseCamera == true {
                Camera(found: found)
            } else if mayUseCamera == false {
                ContentUnavailableView {
                    Label("The app may not use the camera.", systemImage: "video.slash")
                } actions: {
                    Button("Open Settings") { if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) } }
                }
            } else {
                Color.clear
            }
        }
        .task { if DataScannerViewController.isSupported { mayUseCamera = await AVCaptureDevice.requestAccess(for: .video) } }
    }

    private struct Camera: UIViewControllerRepresentable {
        let found: (String) -> Void

        func makeUIViewController(context: Context) -> DataScannerViewController {
            let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])], isHighlightingEnabled: true)
            scanner.delegate = context.coordinator
            return scanner
        }

        func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {
            context.coordinator.found = found
            if !scanner.isScanning { try? scanner.startScanning() }
        }

        static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) { scanner.stopScanning() }

        func makeCoordinator() -> Coordinator { Coordinator(found: found) }

        final class Coordinator: NSObject, DataScannerViewControllerDelegate {
            var found: (String) -> Void
            init(found: @escaping (String) -> Void) { self.found = found }

            func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
                for case .barcode(let code) in addedItems {
                    if let text = code.payloadStringValue { return found(text) }
                }
            }
        }
    }
}
