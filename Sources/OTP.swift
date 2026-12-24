import SwiftUI
import CryptoKit
import VisionKit
import AVFoundation

struct Account: Codable, Identifiable {
    var id = UUID()
    var name: String
    var secret: Data
    var digits = 6
    var period = 30.0
    var alg = "SHA1"

    func code(_ date: Date) -> String {
        let counter = withUnsafeBytes(of: UInt64(date.timeIntervalSince1970 / period).bigEndian) { Data($0) }
        let key = SymmetricKey(data: secret)
        let h: [UInt8]
        switch alg {
        case "SHA256": h = Array(HMAC<SHA256>.authenticationCode(for: counter, using: key))
        case "SHA512": h = Array(HMAC<SHA512>.authenticationCode(for: counter, using: key))
        default: h = Array(HMAC<Insecure.SHA1>.authenticationCode(for: counter, using: key))
        }
        let o = Int(h[h.count - 1] & 0x0f)
        let n = h[o..<o + 4].reduce(UInt32(0)) { $0 << 8 | UInt32($1) } & 0x7fffffff
        let s = String(n % UInt32(pow(10, Double(digits))))
        return String(repeating: "0", count: max(0, digits - s.count)) + s
    }
}

func base32(_ text: String) -> Data? {
    let abc = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")
    var buffer = 0, bits = 0, out = Data()
    for c in text.uppercased() where !c.isWhitespace && c != "=" && c != "-" {
        guard let i = abc.firstIndex(of: c) else { return nil }
        buffer = (buffer << 5 | i) & 0xFFF
        bits += 5
        if bits >= 8 { bits -= 8; out.append(UInt8(truncatingIfNeeded: buffer >> bits)) }
    }
    return out.isEmpty ? nil : out
}

func parse(_ text: String, name: String) -> Account? {
    if let u = URLComponents(string: text), u.scheme == "otpauth" {
        let q = Dictionary((u.queryItems ?? []).map { ($0.name.lowercased(), $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
        let digits = Int(q["digits"] ?? "") ?? 6, period = Double(q["period"] ?? "") ?? 30
        let alg = (q["algorithm"] ?? "SHA1").uppercased()
        guard u.host == "totp", let key = base32(q["secret"] ?? ""), (6...8).contains(digits), period >= 1,
              ["SHA1", "SHA256", "SHA512"].contains(alg) else { return nil }
        return Account(name: String(u.path.dropFirst()), secret: key, digits: digits, period: period, alg: alg)
    }
    return base32(text).map { Account(name: name.isEmpty ? "Без названия" : name, secret: $0) }
}

final class Vault: ObservableObject {
    @Published private(set) var accounts: [Account] = []
    private var writable = false
    private let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                        kSecAttrService as String: "dolphin.totp"]
    init() {
        var q = query
        q[kSecReturnData as String] = true
        var out: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &out)
        if status == errSecSuccess, let d = out as? Data, let list = try? JSONDecoder().decode([Account].self, from: d) {
            accounts = list
            writable = true
        } else {
            writable = status == errSecItemNotFound  // не затирать то, что не удалось прочитать
        }
    }
    func save(_ list: [Account]) -> Bool {
        guard writable, let d = try? JSONEncoder().encode(list) else { return false }
        var status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: d] as CFDictionary)
        if status == errSecItemNotFound {
            var q = query
            q[kSecValueData as String] = d
            q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlocked
            status = SecItemAdd(q as CFDictionary, nil)
        }
        if status == errSecSuccess { accounts = list }
        return status == errSecSuccess
    }
}

struct OTPList: View {
    @StateObject private var vault = Vault()
    @State private var adding = false
    var body: some View {
        TimelineView(.periodic(from: Date(timeIntervalSince1970: 0), by: 1)) { ctx in
            List {
                ForEach(vault.accounts) { a in
                    let left = a.period - ctx.date.timeIntervalSince1970.truncatingRemainder(dividingBy: a.period)
                    Button { UIPasteboard.general.string = a.code(ctx.date); haptic() } label: {
                        VStack(alignment: .leading) {
                            Text(a.name).font(.caption)
                            Text(a.code(ctx.date)).font(.largeTitle.monospacedDigit())
                            ProgressView(value: left, total: a.period)
                        }
                    }
                    .foregroundStyle(.primary)
                    .swipeActions(allowsFullSwipe: false) {
                        Button("Удалить") { _ = vault.save(vault.accounts.filter { $0.id != a.id }) }.tint(.red)
                    }
                }
            }
        }
        .toolbar { Button { adding = true } label: { Image(systemName: "plus") } }
        .sheet(isPresented: $adding) { AddView(vault: vault) }
    }
}

struct AddView: View {
    let vault: Vault
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var secret = ""
    @State private var scanning = false
    @State private var failed = false
    var body: some View {
        NavigationStack {
            Form {
                TextField("Название", text: $name)
                SecureField("Секрет Base32 или otpauth://", text: $secret)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Button { scanning = true } label: { Label("Сканировать QR", systemImage: "qrcode.viewfinder") }
                    .disabled(!DataScannerViewController.isSupported)
                if failed { Text("Не удалось распознать или сохранить").foregroundStyle(.red) }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Добавить") { add(secret) } }
            }
            .sheet(isPresented: $scanning) { QRScanner { scanning = false; add($0) } }
        }
    }
    private func add(_ text: String) {
        if let a = parse(text, name: name), vault.save(vault.accounts + [a]) { haptic(); dismiss() } else { failed = true }
    }
}

struct QRScanner: UIViewControllerRepresentable {
    let onFound: (String) -> Void
    func makeUIViewController(context: Context) -> DataScannerViewController {
        let vc = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])])
        vc.delegate = context.coordinator
        AVCaptureDevice.requestAccess(for: .video) { ok in
            if ok { Task { @MainActor in try? vc.startScanning() } }
        }
        return vc
    }
    func updateUIViewController(_ vc: DataScannerViewController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(onFound: onFound) }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let onFound: (String) -> Void
        private var done = false
        init(onFound: @escaping (String) -> Void) { self.onFound = onFound }
        func dataScanner(_ s: DataScannerViewController, didAdd items: [RecognizedItem], allItems: [RecognizedItem]) {
            for case let .barcode(code) in items {
                if let value = code.payloadStringValue, !done { done = true; onFound(value) }
            }
        }
    }
}
