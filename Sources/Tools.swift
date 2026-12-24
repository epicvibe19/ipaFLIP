import SwiftUI
import CoreNFC
import CoreMotion
import AVFoundation

final class NFCModel: NSObject, ObservableObject, NFCNDEFReaderSessionDelegate {
    @Published var lines: [String] = []
    private var session: NFCNDEFReaderSession?
    func scan() {
        guard NFCNDEFReaderSession.readingAvailable else { lines = ["NFC недоступен на этом устройстве"]; return }
        session = NFCNDEFReaderSession(delegate: self, queue: .main, invalidateAfterFirstRead: true)
        session?.begin()
    }
    func readerSession(_ s: NFCNDEFReaderSession, didDetectNDEFs messages: [NFCNDEFMessage]) {
        lines = messages.flatMap(\.records).map {
            $0.wellKnownTypeURIPayload()?.absoluteString
            ?? $0.wellKnownTypeTextPayload().0
            ?? "\(String(decoding: $0.type, as: UTF8.self)): \($0.payload.count) байт"
        }
        haptic()
    }
    func readerSession(_ s: NFCNDEFReaderSession, didInvalidateWithError error: Error) {
        let code = (error as? NFCReaderError)?.code
        if code != .readerSessionInvalidationErrorFirstNDEFTagRead && code != .readerSessionInvalidationErrorUserCanceled {
            lines = ["Ошибка NFC: \(error.localizedDescription). Проверьте, что подпись включает NFC (платный аккаунт)."]
        }
    }
}

struct NFCView: View {
    @StateObject private var nfc = NFCModel()
    var body: some View {
        List {
            Button { haptic(); nfc.scan() } label: { Label("Считать тег", systemImage: "wave.3.right") }
            ForEach(nfc.lines.indices, id: \.self) { Text(nfc.lines[$0]).textSelection(.enabled) }
        }
    }
}

struct UtilsView: View {
    @State private var x = 0.0
    @State private var y = 0.0
    @State private var torch = false
    @State private var motion = CMMotionManager()
    var body: some View {
        List {
            Section("Уровень") {
                Text(String(format: "X %.1f°   Y %.1f°", x, y)).font(.title.monospacedDigit())
            }
            Toggle(isOn: $torch) { Label("Фонарик", systemImage: "flashlight.on.fill") }
        }
        .onChange(of: torch) { setTorch($0) }
        .onAppear {
            motion.deviceMotionUpdateInterval = 0.1
            motion.startDeviceMotionUpdates(to: .main) { data, _ in
                guard let g = data?.gravity else { return }
                x = asin(max(-1, min(1, g.x))) * 180 / .pi
                y = asin(max(-1, min(1, g.y))) * 180 / .pi
            }
        }
        .onDisappear { motion.stopDeviceMotionUpdates(); torch = false; setTorch(false) }
    }
    private func setTorch(_ on: Bool) {
        guard let d = AVCaptureDevice.default(for: .video), d.hasTorch,
              (try? d.lockForConfiguration()) != nil else { return }
        d.torchMode = on ? .on : .off
        d.unlockForConfiguration()
        haptic()
    }
}
