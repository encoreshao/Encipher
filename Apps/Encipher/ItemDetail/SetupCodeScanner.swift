import EncipherUtilities
import SwiftUI
import UniformTypeIdentifiers
#if os(iOS)
import AVFoundation
import VisionKit
#endif

/// Finds the verification-code setup link among the scanned texts.
enum SetupCode {
    static let notFound = String(localized: "No QR code was found in that image.")
    static let notASetupCode = String(localized: "This QR code isn't a verification code setup.")

    static func link(in texts: [String]) -> String? {
        texts.first { (try? OTPAuthURI($0)) != nil }
    }
}

#if os(iOS)
/// Opens the camera; hidden on devices that can't scan.
struct ScanSetupCodeButton: View {
    let onLink: (String) -> Void
    @State private var isScanning = false

    var body: some View {
        if DataScannerViewController.isSupported {
            RoundIconButton(systemImage: "qrcode.viewfinder", title: "Scan QR Code") { isScanning = true }
                .sheet(isPresented: $isScanning) {
                    ScannerSheet { link in
                        onLink(link)
                        isScanning = false
                    }
                }
        }
    }
}

private struct ScannerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var message: String?
    let onLink: (String) -> Void

    var body: some View {
        NavigationStack {
            CameraScanner(onLink: onLink, message: $message)
                .ignoresSafeArea(edges: .bottom)
                .overlay(alignment: .bottom) {
                    Text(message ?? String(localized: "Point the camera at the QR code the website shows."))
                        .font(.callout)
                        .padding(12)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .padding(24)
                }
                .navigationTitle("Scan QR Code")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                }
        }
    }
}

private struct CameraScanner: UIViewControllerRepresentable {
    let onLink: (String) -> Void
    @Binding var message: String?

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])], isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        let coordinator = context.coordinator
        // The first start also asks for camera access.
        Task {
            guard await AVCaptureDevice.requestAccess(for: .video), (try? scanner.startScanning()) != nil else {
                coordinator.parent.message = String(localized: "The camera isn't available. Allow camera access for Encipher in Settings, or paste the setup key.")
                return
            }
        }
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {}

    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) {
        scanner.stopScanning()
    }

    @MainActor
    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let parent: CameraScanner
        private var isDone = false

        init(_ parent: CameraScanner) { self.parent = parent }

        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            let texts = allItems.compactMap { item in
                if case .barcode(let code) = item { code.payloadStringValue } else { nil }
            }
            guard !isDone, !texts.isEmpty else { return }
            if let link = SetupCode.link(in: texts) {
                isDone = true
                parent.onLink(link)
            } else {
                parent.message = SetupCode.notASetupCode
            }
        }
    }
}
#else
/// Reads the QR code from an image file or a copied screenshot.
struct ReadSetupCodeMenu: View {
    let onImage: (Data) -> Void
    @State private var isChoosingFile = false

    var body: some View {
        Menu {
            Button("Paste Screenshot") {
                onImage(NSImage(pasteboard: .general)?.tiffRepresentation ?? Data())
            }
            Button("Choose Image…") { isChoosingFile = true }
        } label: {
            Image(systemName: "qrcode.viewfinder")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Read QR Code")
        .accessibilityLabel("Read QR Code")
        .fileImporter(isPresented: $isChoosingFile, allowedContentTypes: [.image]) { result in
            guard case .success(let url) = result else { return }
            let isScoped = url.startAccessingSecurityScopedResource()
            defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
            onImage((try? Data(contentsOf: url)) ?? Data())
        }
    }
}
#endif
