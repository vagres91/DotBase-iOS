import SwiftUI
import VisionKit

/// "Connect a TV": DB Music on a Samsung TV shows a code and a QR code. Scanning it here tells the
/// computer this phone is signed in to to accept that code for 3 minutes; the TV then signs in to the
/// computer by itself, with the same DotBase profile, and no password is typed on the TV.
struct TVPairView: View {
    @ObservedObject private var link = ComputerLink.shared
    @Environment(\.dismiss) private var dismiss
    @State private var code = ""
    @State private var message: String?
    @State private var ok = false
    @State private var busy = false

    private var canScan: Bool { DataScannerViewController.isSupported && DataScannerViewController.isAvailable }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if canScan && !ok {
                        QRScanner { value in Task { await submit(value) } }
                            .frame(height: 320)
                            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(Theme.accent.opacity(0.6), lineWidth: 2))
                    }
                    if ok {
                        HStack(spacing: 14) {
                            Image(systemName: "checkmark.circle.fill").font(.system(size: 44)).foregroundStyle(.green)
                            Text("The TV connects to \(link.name) in a few seconds.").font(.dm(17, .bold))
                        }
                        .padding(.vertical, 20)
                    }
                    Text(canScan ? "Point the camera at the code on the TV, or type it." : "Type the code the TV shows.")
                        .font(.dm(15, .medium)).foregroundStyle(.secondary)
                    HStack(spacing: 10) {
                        TextField("ABCD-EFGH", text: $code)
                            .textInputAutocapitalization(.characters)
                            .autocorrectionDisabled()
                            .font(.system(size: 22, weight: .bold, design: .monospaced))
                            .padding(.horizontal, 14).padding(.vertical, 12)
                            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.08)))
                            .submitLabel(.go)
                            .onSubmit { Task { await submit(code) } }
                        Button {
                            Task { await submit(code) }
                        } label: {
                            Text(busy ? "…" : "Connect").font(.dm(16, .bold)).padding(.horizontal, 18).padding(.vertical, 14)
                        }
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.accent))
                        .foregroundStyle(.white)
                        .disabled(busy || code.isEmpty)
                    }
                    if let m = message, !ok {
                        Text(m).font(.dm(14, .medium)).foregroundStyle(.red)
                    }
                    Text("The TV gets the same DotBase profile as this phone (\(link.account)). Nothing is copied to the TV: music and photos keep coming from \(link.name).")
                        .font(.dm(13, .regular)).foregroundStyle(.secondary)
                }
                .padding(20)
            }
            .navigationTitle("Connect a TV")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
    }

    private func submit(_ raw: String) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        if let err = await link.pairTV(raw) {
            ok = false
            message = err
        } else {
            ok = true
            message = nil
        }
    }
}

/// The system QR scanner (VisionKit), stops at the first code.
struct QRScanner: UIViewControllerRepresentable {
    var onCode: (String) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let vc = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])],
                                           qualityLevel: .balanced, isHighlightingEnabled: true)
        vc.delegate = context.coordinator
        return vc
    }

    func updateUIViewController(_ vc: DataScannerViewController, context: Context) {
        if !vc.isScanning && !context.coordinator.done { try? vc.startScanning() }
    }

    static func dismantleUIViewController(_ vc: DataScannerViewController, coordinator: Coordinator) {
        vc.stopScanning()
    }

    func makeCoordinator() -> Coordinator { Coordinator(onCode: onCode) }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let onCode: (String) -> Void
        var done = false
        init(onCode: @escaping (String) -> Void) { self.onCode = onCode }

        func dataScanner(_ scanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            guard !done else { return }
            for item in addedItems {
                if case .barcode(let b) = item, let value = b.payloadStringValue, !ComputerLink.pairCode(value).isEmpty {
                    done = true
                    scanner.stopScanning()
                    onCode(value)
                    return
                }
            }
        }
    }
}
