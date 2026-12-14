import SwiftUI

private final class ChoiceAction: NSObject {
    var select: (Int) -> Void
    init(_ select: @escaping (Int) -> Void) { self.select = select }
    @objc func choose(_ sender: NSMenuItem) { select(sender.tag) }
}

struct PanelContent: View {
    @ObservedObject var state: State
    @Environment(\.accessibilityReduceMotion) private var reduced
    private func l(_ pt: String, _ en: String) -> String { state.l(pt, en) }

    var body: some View {
        VStack(spacing: 0) {
            RoofView(animate: state.animate, stillFrame: state.frozenFrame,
                     happy: state.page == .sample && state.example != nil,
                     hint: l("Maru e Sora no telhado. Pedir uma estrela cadente.",
                             "Maru and Sora on the roof. Make a shooting star."))
                .overlay(alignment: .top) {
                    HStack {
                        if state.page == .home {
                            IconKey(symbol: "xmark", hint: l("Fechar", "Close")) { state.hidePanel?() }
                        } else {
                            IconKey(symbol: "chevron.left", hint: l("Voltar", "Back")) { state.leaveDetail() }
                        }
                        Spacer()
                        if state.page != .settings {
                            IconKey(symbol: "gearshape.fill", hint: l("Ajustes", "Settings") + "   ⌘⌥P") {
                                state.leaveDetail()
                                state.page = .settings
                            }
                        } else {
                            IconKey(symbol: "xmark", hint: l("Fechar", "Close")) { state.hidePanel?() }
                        }
                    }.padding(13)
                }
            VStack(alignment: .leading, spacing: 0) {
                heading.frame(height: 43)
                Group {
                    switch state.page {
                    case .home:
                        if let problem = state.problem { failed(problem) }
                        else if state.access.ready { home }
                        else { setup }
                    case .settings: settings
                    case .sample: detail(sample: true)
                    case .recent: detail(sample: false)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .id(state.page).transition(.opacity)
                Separator()
                footer.frame(height: 48)
            }
            .padding(.horizontal, 25).padding(.top, 8).padding(.bottom, 4)
        }
        .animation(reduced ? nil : .easeOut(duration: 0.15), value: state.page)
        .frame(width: Paint.panel.width, height: Paint.panel.height)
        .foregroundStyle(Paint.bright)
        .font(Paint.font(14, .medium))
        .background(Paint.background)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
            .strokeBorder(Paint.bright.opacity(0.20), lineWidth: 1))
        .environment(\.colorScheme, .light)
    }

    private var heading: some View {
        HStack(spacing: 0) {
            if state.page == .home {
                Pixel(Lettering.logo, 3).accessibilityLabel("Nekoe")
            } else {
                let title = state.page == .settings ? l("Ajustes", "Settings") :
                    state.page == .sample ? l("Exemplo", "Example") : l("Última frase", "Last dictation")
                Text(title).font(Paint.font(23, .bold))
            }
            Spacer()
            if !state.access.canQuit {
                status(l("⌘J em uso", "⌘J unavailable"), Paint.pink)
            } else if state.page == .settings {
                Text("Fonlume 3").font(Paint.mono(12)).foregroundStyle(Paint.secondary)
            } else if state.problem != nil {
                status(l("Indisponível", "Unavailable"), Paint.pink)
            } else if !state.ready {
                status(l("Carregando", "Loading"), Paint.honey)
            } else if state.page != .home {
                let result = state.page == .sample ? state.example : state.last
                if let a = result?.speechMS, let b = result?.editMS {
                    Text("\(a + b) ms").font(Paint.mono(12)).foregroundStyle(Paint.mint)
                        .help(l("Voz \(a) ms, edição \(b) ms", "Speech \(a) ms, editing \(b) ms"))
                }
            } else if state.access.ready {
                status(l("Pronto", "Ready"), Paint.mint)
            } else {
                status(l("Configuração", "Setup"), Paint.honey)
            }
        }
    }

    private func status(_ word: String, _ color: Color) -> some View {
        HStack(spacing: 7) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(word).font(Paint.font(13, .semibold)).foregroundStyle(color)
        }
    }

    private var home: some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer(minLength: 3)
            HStack(spacing: 7) {
                Text(l("Segure", "Hold"))
                SmallKey(name: state.label(state.trigger))
                Text(l("para falar", "to talk"))
            }
            .font(Paint.font(22, .bold)).lineLimit(1).minimumScaleFactor(0.8)
            .accessibilityElement(children: .combine)
            Text(l("Solte para escrever onde está o cursor.", "Release to type at your cursor."))
                .font(Paint.font(15)).foregroundStyle(Paint.secondary).padding(.top, 7)
            Spacer()
            Separator().padding(.bottom, 5)
            row("globe", l("Idioma da fala", "Spoken language")) {
                choose(SpokenLanguage.allCases, value: $state.language, display: state.label)
            }
            setting("wand.and.stars", l("Corrigir texto", "Polish text"), $state.edit)
                .help(l("Organiza a fala e aplica suas autocorreções.",
                        "Removes false starts and applies spoken corrections."))
            Spacer(minLength: 2)
        }
    }

    private var setup: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(l("Ative o ditado", "Set up dictation")).font(Paint.font(20, .bold))
            Text(l("Sua voz e seu texto ficam neste Mac.", "Your voice and text stay on this Mac."))
                .font(Paint.font(14)).foregroundStyle(Paint.secondary).padding(.top, 3)
            Spacer(minLength: 5)
            permission("mic", l("Microfone", "Microphone"), .mic, state.access.mic,
                       l("Ouvir só enquanto você segura o atalho.", "Listen only while you hold the shortcut."))
            permission("text.cursor", l("Acessibilidade", "Accessibility"), .access, state.access.accessibility,
                       l("Inserir o resultado na seleção atual.", "Insert the result into the focused field."))
            permission("keyboard", l("Atalho", "Shortcut") + "   " + state.label(state.trigger),
                       .keys, state.access.keys,
                       l("Detectar a tecla pelo Monitoramento de Entrada.",
                         "Detect the key using Input Monitoring."))
            Spacer(minLength: 4)
        }.padding(.top, 6)
    }

    private func permission(_ symbol: String, _ title: String, _ kind: Resource, _ done: Bool,
                            _ hint: String) -> some View {
        row(symbol, title) {
            if done {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Paint.mint)
                    .font(.system(size: 17)).accessibilityLabel(l("Ativo", "Allowed"))
            } else {
                Button { state.allow(kind) } label: {
                    Text(state.opening == kind ? l("Abrir ajustes", "Open settings") : l("Permitir", "Allow"))
                        .font(Paint.font(13, .semibold)).padding(.horizontal, 13)
                        .frame(height: 27).background(Paint.well, in: Capsule())
                }.buttonStyle(Press(tint: Paint.sky)).accessibilityLabel(l("Permitir ", "Allow ") + title)
            }
        }.help(hint)
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: 0) {
            row("keyboard", l("Segure para falar", "Hold to talk")) {
                choose(Trigger.allCases, value: $state.trigger, display: state.label)
            }
            row("character.bubble", l("Idioma do app", "App language")) {
                Button { state.english.toggle() } label: {
                    HStack(spacing: 7) {
                        Text("PT").foregroundStyle(state.english ? Paint.secondary : Paint.honey)
                        Text("/").foregroundStyle(Paint.line)
                        Text("EN").foregroundStyle(state.english ? Paint.honey : Paint.secondary)
                    }.font(Paint.mono(13, .semibold)).frame(height: 28)
                }.buttonStyle(Press()).accessibilityLabel(l("Mudar para inglês", "Switch to Portuguese"))
            }
            setting("captions.bubble", l("Prévia ao falar", "Live preview"), $state.live)
            setting("sparkles", l("Animações", "Animations"), $state.animate)
            if state.trigger == .function {
                Button {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension") {
                        NSWorkspace.shared.open(url)
                    }
                } label: {
                    HStack(spacing: 5) {
                        Text(l("Fn abre emojis? Em Teclado, escolha “Não fazer nada”.",
                               "Does Fn show emoji? Set Globe to “Do Nothing” in Keyboard."))
                            .lineLimit(2).multilineTextAlignment(.leading).minimumScaleFactor(0.93)
                        Image(systemName: "arrow.up.right").font(.system(size: 10, weight: .bold))
                    }.font(Paint.font(12)).padding(.top, 3)
                }.buttonStyle(Press(tint: Paint.sky))
            } else {
                Text(l("Esc cancela. A gravação dura até 90 segundos.", "Esc cancels. Each take lasts up to 90 seconds."))
                    .font(Paint.font(12)).foregroundStyle(Paint.secondary).padding(.top, 3)
            }
        }
    }

    private func failed(_ code: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(l("Não consegui carregar o Fonlume.", "Couldn’t load Fonlume.")).font(Paint.font(18, .bold))
            Text(code == "weights" ?
                 l("Os pesos estão incompletos. Rode o mesmo script de configuração para verificá-los.",
                   "Model files are incomplete. Run the same setup script to verify them.") :
                 l("Feche outros apps que usam muita memória e tente novamente.",
                   "Close other memory-intensive apps and try again."))
                .font(Paint.font(14)).foregroundStyle(Paint.secondary)
            Button { state.reload() } label: {
                Label(l("Tentar novamente", "Try again"), systemImage: "arrow.clockwise")
            }.buttonStyle(Press(tint: Paint.sky))
        }.padding(.top, 16)
    }

    @ViewBuilder private func detail(sample: Bool) -> some View {
        let result = sample ? state.example : state.last
        if let result {
            let contents = VStack(alignment: .leading, spacing: 0) {
                transcript(l("Transcrição", "Transcript"), result.raw ?? "", subdued: true)
                Separator().padding(.vertical, 10)
                transcript(l("Texto final", "Final text"), result.text ?? "", subdued: false)
            }.padding(.vertical, 6)
            ViewThatFits(in: .vertical) {
                contents.fixedSize(horizontal: false, vertical: true)
                ScrollView { contents.padding(.trailing, 10).textSelection(.enabled) }
            }
        } else if state.sampleFailed {
            Text(l("A voz de exemplo não está disponível. Confira as vozes do macOS.",
                   "The sample voice is unavailable. Check the macOS voices."))
                .foregroundStyle(Paint.secondary).padding(.top, 24)
        } else {
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text(l("Ouvindo o exemplo local…", "Processing the local sample…"))
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func transcript(_ title: String, _ value: String, subdued: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title.uppercased()).tracking(1.2).font(Paint.mono(10, .semibold))
                .foregroundStyle(subdued ? Paint.secondary : Paint.mint)
            Text(value).font(Paint.font(15, subdued ? .regular : .semibold))
                .lineSpacing(2).foregroundStyle(subdued ? Paint.text : Paint.bright)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var footer: some View {
        HStack(spacing: 18) {
            switch state.page {
            case .home:
                link("play.circle", l("Testar exemplo", "Try sample")) { state.trySample() }
                    .disabled(state.problem != nil)
                if state.last != nil {
                    link("text.alignleft", l("Última frase", "Last text"), state.recovery == nil ? Paint.secondary : Paint.honey) {
                        state.page = .recent
                    }.help(l("Disponível por 90 segundos.", "Available for 90 seconds."))
                }
            case .settings:
                link("chevron.left", l("Voltar", "Back")) { state.leaveDetail() }
            case .sample:
                link("speaker.wave.2", l("Ouvir", "Listen")) { state.listen() }
                    .disabled(state.exampleAudio == nil)
                copyButton(state.example)
            case .recent:
                copyButton(state.last)
                link("trash", l("Descartar", "Discard"), Paint.secondary) { state.forget() }
            }
            Spacer(minLength: 0)
            Button { state.quit?() } label: {
                HStack(spacing: 7) {
                    Text(l("Sair", "Quit")).font(Paint.font(13, .medium))
                    if state.access.canQuit { SmallKey(name: "⌘ J", compact: true) }
                }.frame(height: 29)
            }.buttonStyle(Press(tint: Paint.secondary))
        }.lineLimit(1)
    }

    private func copyButton(_ result: Response?) -> some View {
        link(state.copied ? "checkmark" : "doc.on.doc",
             state.copied ? l("Copiado", "Copied") : l("Copiar", "Copy")) {
            if let text = result?.text { state.copy(text) }
        }.disabled(result?.text == nil)
    }

    private func link(_ icon: String, _ text: String, _ tint: Color = Paint.sky,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 14, weight: .medium))
                Text(text).font(Paint.font(13, .semibold))
            }.frame(height: 29)
        }.buttonStyle(Press(tint: tint))
    }

    private func row<C: View>(_ icon: String, _ title: String,
                              @ViewBuilder control: () -> C) -> some View {
        HStack(spacing: 11) {
            Stamp(icon).frame(width: 21)
            Text(title).font(Paint.font(15, .medium)).foregroundStyle(Paint.text)
            Spacer()
            control()
        }.frame(height: 41)
    }

    private func setting(_ icon: String, _ title: String, _ value: Binding<Bool>) -> some View {
        row(icon, title) { LightSwitch(enabled: value, title: title) }
    }

    private func choose<T: Equatable>(_ choices: [T], value: Binding<T>,
                                      display: @escaping (T) -> String) -> some View {
        Button {
            let menu = NSMenu()
            let action = ChoiceAction { value.wrappedValue = choices[$0] }
            for (i, item) in choices.enumerated() {
                let entry = menu.addItem(withTitle: display(item), action: #selector(ChoiceAction.choose(_:)), keyEquivalent: "")
                entry.tag = i
                entry.target = action
                entry.state = item == value.wrappedValue ? .on : .off
            }
            withExtendedLifetime(action) { _ = menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil) }
        } label: {
            HStack(spacing: 7) {
                Text(display(value.wrappedValue)).font(Paint.font(14, .semibold))
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 10, weight: .bold))
            }.frame(height: 30)
        }.buttonStyle(Press(tint: Paint.sky))
    }
}
