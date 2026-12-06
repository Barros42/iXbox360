// Ajustes (⌘,): o idioma do app. O macOS só troca o idioma de um app quando ele abre, então a troca pede para reabrir.

import SwiftUI
import AppKit

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @State private var chosen = AppLanguage.chosen
    @State private var nextLaunch = AppLanguage.nextLaunch

    var body: some View {
        Form {
            Section {
                Picker("Idioma", selection: $chosen) {
                    ForEach(AppLanguage.allCases) { language in
                        Text(verbatim: language.displayName).tag(language)
                    }
                }
                .onChange(of: chosen) { _, language in
                    AppLanguage.chosen = language
                    nextLaunch = AppLanguage.nextLaunch
                }
                if nextLaunch != AppLanguage.current {
                    HStack(alignment: .firstTextBaseline) {
                        Text("O idioma muda quando o iXbox360 abrir de novo.")
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Button("Reabrir agora") { AppLanguage.relaunch() }
                            .disabled(model.isRunning)
                            .help(model.isRunning ? "Espere a tarefa em andamento terminar" : "")
                    }
                }
            } footer: {
                Text("Português, English e Español. Automático usa o idioma do macOS (Ajustes do Sistema › Geral › Idioma e Região).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
    }
}

extension AppLanguage {
    /// Fecha o app e abre de novo, para o idioma novo valer. Um processo à parte espera o app fechar e abre de novo;
    /// se o app não fechar em 30 s (a pessoa cancelou), não abre nada.
    @MainActor static func relaunch() {
        UserDefaults.standard.synchronize()
        let pid = ProcessInfo.processInfo.processIdentifier
        let script = "i=0; while /bin/kill -0 \(pid) 2>/dev/null && [ $i -lt 150 ]; do /bin/sleep 0.2; i=$((i+1)); done; "
            + "/bin/kill -0 \(pid) 2>/dev/null || /usr/bin/open \"$0\""
        let helper = Process()
        helper.executableURL = URL(fileURLWithPath: "/bin/sh")
        helper.arguments = ["-c", script, Bundle.main.bundlePath]
        do {
            try helper.run()
        } catch {
            NSSound.beep()
            return
        }
        NSApp.terminate(nil)
    }
}
