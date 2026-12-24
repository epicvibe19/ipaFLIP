import SwiftUI

@main struct DolphinApp: App {
    var body: some Scene {
        WindowGroup {
            TabView {
                ToolsView().tabItem { Label("Инструменты", systemImage: "wrench.and.screwdriver") }
                SystemView().tabItem { Label("Система", systemImage: "gearshape.2") }
            }
        }
    }
}

func haptic() {
    DispatchQueue.main.async { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
}

struct ToolsView: View {
    @AppStorage("xp") private var xp = 0
    var body: some View {
        NavigationStack {
            List {
                VStack(spacing: 8) {
                    Text(xp < 10 ? "🐬" : xp < 30 ? "🐬✨" : "👑🐬🌊")
                        .font(.system(size: CGFloat(44 + min(xp, 30))))
                    Text(xp < 10 ? "Малыш" : xp < 30 ? "Исследователь" : "Легенда океана")
                        .font(.headline)
                }.frame(maxWidth: .infinity)
                link("Bluetooth", "dot.radiowaves.left.and.right") { BLEList() }
                link("NFC", "wave.3.right") { NFCView() }
                link("Аутентификатор", "lock.shield") { OTPList() }
                link("Уровень и фонарик", "level") { UtilsView() }
            }.navigationTitle("Dolphin Kit")
        }
    }
    private func link<V: View>(_ title: String, _ icon: String, @ViewBuilder _ view: @escaping () -> V) -> some View {
        NavigationLink {
            view().navigationTitle(title).onAppear { xp += 1; haptic() }
        } label: { Label(title, systemImage: icon) }
    }
}

struct SystemView: View {
    private var jailbroken: Bool {
        ["/var/jb", "/Applications/Cydia.app"].contains { FileManager.default.fileExists(atPath: $0) }
    }
    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                Image(systemName: "lock.fill").font(.largeTitle)
                Text(jailbroken ? "Джейлбрейк найден. Системные функции пока не реализованы." : "Требуется джейлбрейк")
                    .multilineTextAlignment(.center)
            }
            .padding().foregroundStyle(.secondary).navigationTitle("Система")
        }
    }
}
