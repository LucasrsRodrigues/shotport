import AppKit
import SwiftUI

@main
struct LabApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    var body: some Scene {
        Window("Shotport Lab", id: "lab") { LabView(lab: delegate.lab).frame(minWidth: 720, minHeight: 560) }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    @MainActor let lab = Lab()

    @MainActor func applicationDidFinishLaunching(_ n: Notification) {
        lab.registerHotKey()
        // `open -a "Shotport Lab" --args --run capture` roda uma prova sozinha e grava no log.
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "--run"), i + 1 < args.count {
            let name = args[i + 1], quit = args.contains("--quit")
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(600))
                await lab.run(name)
                if quit { NSApp.terminate(nil) }
            }
        }
    }
}

struct LabView: View {
    @ObservedObject var lab: Lab
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Gravação de Tela: \(lab.screenPermission ? "✅ concedida" : "❌ não")")
                Text("Acessibilidade: \(lab.axPermission ? "✅" : "—")")
                Spacer()
                Button("Pedir permissões") { lab.requestPermissions() }
                Button("Abrir log") { NSWorkspace.shared.open(Lab.logURL) }
            }
            Text("Atalho global do overlay: ⌃⌥⌘S (teste em tela cheia, Mission Control, menu aberto, outro Space)")
                .font(.callout).foregroundStyle(.secondary)
            HStack {
                Button("1 · Captura de área") { Task { await lab.run("capture") } }
                Button("2 · Rolagem (20 s, role a janela da frente)") { Task { await lab.run("scroll") } }
                Button("2b · Rolagem automática") { Task { await lab.run("autoscroll") } }
            }
            HStack {
                Button("3 · Gravar 15 s") { Task { await lab.run("record15") } }
                Button("3 · Gravar 10 min") { Task { await lab.run("record600") } }
                Button("6 · Overlay agora") { Task { await lab.run("overlay") } }
                Button("7 · Assinatura") { Task { await lab.run("signature") } }
            }
            Divider()
            ScrollView { Text(lab.log).font(.system(.caption, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
        }
        .padding(20)
        .onAppear { lab.refreshPermissions() }
    }
}
