import SwiftUI
import AppKit

@main
struct IXbox360App: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var model = AppModel.shared

    var body: some Scene {
        Window("iXbox360", id: "main") {
            ContentView()
                .environmentObject(model)
                .frame(minWidth: 1120, minHeight: 660)
                .tint(.green)
        }
        .windowResizability(.contentMinSize)
        .defaultSize(width: 1200, height: 760)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Adicionar jogos…") { model.pickISOs() }
                    .keyboardShortcut("o")
            }
            CommandGroup(replacing: .help) {
                ManualMenuButton()
            }
        }

        // o passo a passo, numa janela à parte para ficar aberta enquanto se segue
        Window("Manual do iXbox360", id: "manual") {
            ManualView()
                .environmentObject(model)
                .tint(.green)
        }
        .defaultSize(width: 640, height: 780)

        // Ajustes (⌘,): o idioma
        Settings {
            SettingsView()
                .environmentObject(model)
                .tint(.green)
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Jogos arrastados para o ícone do app no Dock ou abertos com "Abrir com".
    func application(_ application: NSApplication, open urls: [URL]) {
        AppModel.shared.add(urls)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let model = AppModel.shared
        guard model.isRunning else { return .terminateNow }
        let alert = NSAlert()
        switch model.busy {
        case .format:
            alert.messageText = String(localized: "O disco está sendo formatado")
            alert.informativeText = String(localized: "Espere terminar: sair agora pode deixar o disco sem formatação.")
            alert.addButton(withTitle: String(localized: "OK"))
            alert.runModal()
            return .terminateCancel
        case .exploit:
            alert.messageText = String(localized: "O exploit está sendo instalado")
            alert.informativeText = String(localized: "Se sair agora, a instalação fica incompleta (dá para completar depois).")
        case .ftp:
            alert.messageText = String(localized: "Uma transferência pelo FTP está em andamento")
            alert.informativeText = String(localized: "Se sair agora, o arquivo atual fica incompleto (mandando de novo, o que já foi não é repetido).")
        default:
            alert.messageText = String(localized: "Uma conversão está em andamento")
            alert.informativeText = String(localized: "Se sair agora, o jogo atual vai ficar incompleto.")
        }
        alert.addButton(withTitle: String(localized: "Continuar"))
        alert.addButton(withTitle: String(localized: "Sair mesmo assim"))
        if alert.runModal() == .alertSecondButtonReturn {
            AppModel.shared.cancel()
            return .terminateNow
        }
        return .terminateCancel
    }
}
