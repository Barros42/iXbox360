// O manual: o passo a passo do disco externo até o Xbox 360 rodando o Aurora direto do HD (Bad Avatar HDD).
// Abre pelo botão Manual, embaixo na barra lateral, e pelo menu Ajuda. O README.md tem o mesmo texto.

import SwiftUI

struct ManualStep: Identifiable {
    let id: Int
    let title: String
    /// Markdown simples (**negrito**, `código`).
    let text: String
    let symbol: String
}

enum Manual {
    static let steps: [ManualStep] = [
        ManualStep(id: 1, title: String(localized: "Formatar o disco externo"),
                   text: String(localized: "Ligue o disco externo no Mac. Na aba **Preparar disco**, escolha o disco e clique em **Apagar e formatar…**. Ele fica em FAT32, o formato que o Xbox 360 lê. Tudo o que está no disco é apagado."),
                   symbol: "externaldrive"),
        ManualStep(id: 2, title: String(localized: "Instalar o exploit"),
                   text: String(localized: "Na aba **Exploit**, clique em **Instalar exploit**. Se você marcou **Instalar o exploit** ao formatar, isso já foi feito. No fim, ejete o disco (botão ⏏ no alto da janela)."),
                   symbol: "key"),
        ManualStep(id: 3, title: String(localized: "Ligar o Xbox 360, abrir o Aurora e ativar o FTP"),
                   text: String(localized: "Ligue o disco externo no Xbox 360 e ligue o console. O exploit roda e abre o Aurora; se ele pedir algum passo, siga as instruções dele. No Aurora, confira se o servidor FTP está ligado e aperte **Back** no controle para ver o IP do Xbox 360. Com o Mac na mesma rede, conecte na aba **FTP**."),
                   symbol: "network"),
        ManualStep(id: 4, title: String(localized: "Instalar o Bad Avatar HDD"),
                   text: String(localized: "Na aba **FTP**, clique em **Instalar Bad Avatar HDD…**, deixe o disco **Hdd1** e clique em **Instalar**. O app copia o Bad Avatar HDD para a raiz do HD do Xbox 360 e cria a pasta `Put_Games_Here`, onde vão os jogos."),
                   symbol: "externaldrive.badge.plus"),
        ManualStep(id: 5, title: String(localized: "Tirar o disco externo"),
                   text: String(localized: "Quando a instalação terminar, tire o disco externo do Xbox 360. Daqui para frente, o exploit roda do HD."),
                   symbol: "eject"),
        ManualStep(id: 6, title: String(localized: "Reiniciar o Xbox 360"),
                   text: String(localized: "Desligue o Xbox 360 e ligue de novo, sem o disco externo."),
                   symbol: "arrow.clockwise"),
        ManualStep(id: 7, title: String(localized: "Testar"),
                   text: String(localized: "O Bad Avatar HDD roda sozinho e abre o Aurora. Se abriu, está pronto. Se não abriu, ligue o disco externo de novo, rode o exploit e abra **Instalar Bad Avatar HDD…** na aba **FTP**: a janela mostra se falta alguma coisa."),
                   symbol: "checkmark.seal"),
    ]

    /// Depois de pronto: onde pôr os jogos.
    static let afterwards: [String] = [
        String(localized: "No Aurora, cadastre a pasta dos jogos: em **Settings › Content › Scan Paths**, adicione `Hdd1:\\Put_Games_Here`."),
        String(localized: "Mande os jogos pela aba **Jogos**, com **Mandar para: Xbox 360 pela rede**. Eles vão para `/Hdd1/Put_Games_Here`."),
        String(localized: "Na aba **FTP**, no modo **Jogos**, veja os jogos instalados, baixe para o Mac ou desinstale."),
    ]

    /// Jogos que foram pelo disco externo: o Aurora do HD não acha sozinho.
    static let externalDiskIntro = String(localized: "Se você puser os jogos no disco externo (aba **Jogos**, **Mandar para: Disco externo**), o Aurora do HD não acha eles sozinho. Faça **uma** destas duas coisas:")
    static let externalDiskOptions: [String] = [
        String(localized: "**Passar os jogos para o HD interno:** copie as pastas de dentro de `Games`, no disco externo, para `Hdd1:\\Put_Games_Here`, pelo gerenciador de arquivos do Aurora. Da próxima vez, mandar pela rede já põe os jogos direto no HD."),
        String(localized: "**Apontar o Aurora para o disco externo:** em **Settings › Content › Scan Paths**, adicione `Usb0:\\Games`. Aí o disco externo tem que ficar ligado no Xbox 360 para jogar."),
    ]
}

struct ManualView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 12) {
                    Image(systemName: "book.fill")
                        .font(.system(size: 28))
                        .foregroundStyle(Color.app)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Manual do iXbox360").font(.title2.weight(.bold))
                        Text("Do disco externo ao Xbox 360 abrindo o Aurora direto do HD. Siga na ordem.")
                            .foregroundStyle(.secondary)
                    }
                }

                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Manual.steps) { step in
                        stepCard(step)
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    Label("Depois: os jogos", systemImage: "gamecontroller").font(.headline)
                    ForEach(Manual.afterwards, id: \.self) { line in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("•").foregroundStyle(.secondary)
                            Text(.init(line)).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    externalDiskBox
                        .padding(.vertical, 4)
                    HStack(spacing: 8) {
                        Button("Abrir a aba Jogos") { go(.games) }
                        Button("Abrir FTP › Jogos") { go(.ftp); model.ftpMode = .games }
                            .disabled(!model.ftpConnected)
                    }
                    .controlSize(.small)
                    .padding(.top, 2)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.secondary.opacity(0.07)))
            }
            .padding(22)
        }
        .frame(minWidth: 560, idealWidth: 640, minHeight: 500, idealHeight: 760)
    }

    /// As duas saídas para jogos no disco externo, com o "ou" entre elas.
    private var externalDiskBox: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Jogos no disco externo", systemImage: "externaldrive").font(.subheadline.weight(.semibold))
            Text(.init(Manual.externalDiskIntro)).fixedSize(horizontal: false, vertical: true)
            ForEach(Array(Manual.externalDiskOptions.enumerated()), id: \.offset) { index, option in
                if index > 0 {
                    Text("ou").font(.callout.weight(.semibold)).foregroundStyle(.secondary).padding(.leading, 22)
                }
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(index + 1).").monospacedDigit().foregroundStyle(.secondary)
                    Text(.init(option)).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.08)))
    }

    private func stepCard(_ step: ManualStep) -> some View {
        let done = isDone(step.id)
        return HStack(alignment: .top, spacing: 12) {
            ZStack {
                Circle().fill(done ? Color.green : Color.secondary.opacity(0.18))
                if done {
                    Image(systemName: "checkmark").font(.system(size: 12, weight: .heavy)).foregroundStyle(.white)
                } else {
                    Text("\(step.id)").font(.system(size: 13, weight: .bold)).monospacedDigit()
                }
            }
            .frame(width: 26, height: 26)
            VStack(alignment: .leading, spacing: 5) {
                Label(step.title, systemImage: step.symbol).font(.headline)
                Text(.init(step.text))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                action(for: step.id)
                    .controlSize(.small)
                    .padding(.top, 2)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(done ? Color.green.opacity(0.07) : Color.secondary.opacity(0.05)))
    }

    /// Os passos que o app consegue conferir: disco formatado, exploit completo, FTP conectado e Bad Avatar HDD instalado.
    private func isDone(_ id: Int) -> Bool {
        switch id {
        case 1: return model.diskStepDone
        case 2: return model.exploitStepDone
        case 3: return model.ftpConnected
        case 4: return model.ftpConnected && model.badAvatarComplete
        default: return false
        }
    }

    @ViewBuilder private func action(for id: Int) -> some View {
        switch id {
        case 1: Button("Abrir Preparar disco") { go(.disk) }
        case 2: Button("Abrir Exploit") { go(.exploit) }
        case 3: Button(model.ftpConnected ? "Abrir FTP (conectado)" : "Abrir FTP") { go(.ftp) }
        case 4:
            Button("Instalar Bad Avatar HDD…") { go(.ftp); model.openBadAvatar() }
                .disabled(!model.ftpConnected || model.ftpBusy)
                .help(model.ftpConnected ? "" : "Conecte no Xbox 360 na aba FTP primeiro (passo 3)")
        default: EmptyView()
        }
    }

    /// Leva a janela principal para a frente, na aba pedida.
    private func go(_ tab: AppTab) {
        model.tab = tab
        openWindow(id: "main")
    }
}

/// Item do menu Ajuda que abre o manual.
struct ManualMenuButton: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Manual do iXbox360") { openWindow(id: "manual") }
            .keyboardShortcut("?", modifiers: .command)
    }
}
