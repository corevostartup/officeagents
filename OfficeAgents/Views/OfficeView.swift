import SwiftUI
import AppKit
import UniformTypeIdentifiers
import WebKit
import AVKit
import AVFoundation
import Speech
import SpriteKit


/// Launcher permanente da barra superior + vigia.
/// O ícone fica mesmo com a janela fechada; só encerra de verdade
/// pelo menu "Encerrar launcher" (clique manual do usuário).
/// O vigia (LaunchAgent + script) relança o app se ele fechar/cair,
/// exceto quando o usuário encerrou o launcher manualmente.

/// Empresa Remota (item 19, etapas 1-3): relay Cloudflare Free.
/// Host publica snapshot só quando muda; viewer assiste; presença pelo nome.
final class RemoteRelay: ObservableObject {
    static let shared = RemoteRelay()
    @Published var status = "desconectado"
    @Published var viewers: [String] = []
    @Published var mirror: [String: Any] = [:]
    @Published var mirrorAt: Date?
    private var task: URLSessionWebSocketTask?
    private var lastHash = 0
    var isHost = false

    func connect(relay: String, code: String, name: String, host: Bool) {
        disconnect()
        var base = relay.trimmingCharacters(in: .whitespaces)
        if base.hasPrefix("https://") { base = "wss://" + base.dropFirst(8) }
        if base.hasPrefix("http://") { base = "ws://" + base.dropFirst(7) }
        let q = "room=\(code)&role=\(host ? "host" : "viewer")&name=\(name.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? name)"
        guard !base.isEmpty, !code.isEmpty, !name.isEmpty,
              let url = URL(string: "\(base)/?\(q)") else {
            status = "preencha relay, código e nome"; return
        }
        isHost = host
        let t = URLSession.shared.webSocketTask(with: url)
        task = t; t.resume()
        status = host ? "publicando esta empresa…" : "conectando para assistir…"
        receive()
    }
    func disconnect() { task?.cancel(with: .goingAway, reason: nil); task = nil; viewers = [] }
    private func receive() {
        task?.receive { [weak self] result in
            DispatchQueue.main.async {
                guard let self else { return }
                switch result {
                case .failure:
                    self.status = "sem sinal — confira relay/código e tente de novo"
                case .success(let msg):
                    if case .string(let text) = msg,
                       let data = text.data(using: .utf8),
                       let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                        if obj["type"] as? String == "presence" {
                            self.viewers = obj["viewers"] as? [String] ?? []
                            if self.isHost { self.status = "ao vivo para \(self.viewers.count) espectador(es)" }
                        } else if obj["type"] as? String == "snapshot",
                                  let snap = obj["data"] as? [String: Any] {
                            self.mirror = snap; self.mirrorAt = Date()
                            self.status = "assistindo ao vivo"
                        }
                    }
                    self.receive()
                }
            }
        }
    }
    /// Só envia quando o snapshot muda (cota do plano Free é do dono).
    func publish(_ snapshot: [String: Any]) {
        guard isHost, let task,
              let data = try? JSONSerialization.data(withJSONObject: ["type": "snapshot", "data": snapshot]),
              let text = String(data: data, encoding: .utf8) else { return }
        let h = text.hashValue
        guard h != lastHash else { return }
        lastHash = h
        task.send(.string(text)) { _ in }
    }
}

final class LauncherController: NSObject, NSWindowDelegate {
    static let shared = LauncherController()
    private var item: NSStatusItem?
    private var heartbeat: Timer?
    static var supportDir: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/OfficeAgents")
    }
    func install() {
        if item == nil {
            let it = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            it.button?.image = NSImage(systemSymbolName: "cup.and.saucer.fill", accessibilityDescription: "OfficeAgents")
            let menu = NSMenu()
            menu.addItem(NSMenuItem(title: "Abrir OfficeAgents", action: #selector(openApp), keyEquivalent: ""))
            menu.addItem(.separator())
            menu.addItem(NSMenuItem(title: "Fechar / Encerrar", action: #selector(stopLauncher), keyEquivalent: ""))
            menu.items.forEach { $0.target = self }
            it.menu = menu
            item = it
        }
        try? FileManager.default.removeItem(at: Self.supportDir.appendingPathComponent("launcher-stopped"))
        NSApp.windows.forEach { $0.delegate = self }
        installWatchdog()
        heartbeat?.invalidate()
        heartbeat = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { _ in
            try? "\(Date().timeIntervalSince1970)".write(
                to: Self.supportDir.appendingPathComponent("heartbeat"),
                atomically: true, encoding: .utf8)
        }
        heartbeat?.fire()
    }
    func showUpdate(_ phase: String) {
        DispatchQueue.main.async {
            self.item?.button?.title = phase.isEmpty ? "" : " ⟳"
            self.item?.button?.toolTip = phase.isEmpty ? "OfficeAgents" : "Atualização automática: \(phase)"
        }
    }
    @objc private func openApp() {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        NSApp.windows.first?.makeKeyAndOrderFront(nil)
    }
    /// X fecha só a janela: some do Dock, ícone do topo fica e o
    /// sistema continua rodando em segundo plano.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        sender.orderOut(nil)
        NSApp.setActivationPolicy(.accessory)
        return false
    }
    @objc private func stopLauncher() {
        try? "manual".write(to: Self.supportDir.appendingPathComponent("launcher-stopped"),
                            atomically: true, encoding: .utf8)
        NSApp.terminate(nil)
    }
    private func installWatchdog() {
        let fm = FileManager.default
        try? fm.createDirectory(at: Self.supportDir, withIntermediateDirectories: true)
        let appPath = Bundle.main.bundleURL.path
        let script = """
        #!/bin/zsh
        APP="\(appPath)"
        STOP="$HOME/Library/Application Support/OfficeAgents/launcher-stopped"
        while true; do
          if [ -f "$STOP" ]; then sleep 5; continue; fi
          if ! pgrep -f "$APP/Contents/MacOS/" >/dev/null; then open "$APP"; fi
          sleep 5
        done
        """
        let scriptURL = Self.supportDir.appendingPathComponent("watchdog.sh")
        try? script.write(to: scriptURL, atomically: true, encoding: .utf8)
        let agents = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents")
        try? fm.createDirectory(at: agents, withIntermediateDirectories: true)
        let plist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict>
        <key>Label</key><string>com.officeagents.watchdog</string>
        <key>ProgramArguments</key><array><string>/bin/zsh</string><string>\(scriptURL.path)</string></array>
        <key>RunAtLoad</key><true/><key>KeepAlive</key><true/>
        </dict></plist>
        """
        let plistURL = agents.appendingPathComponent("com.officeagents.watchdog.plist")
        if !fm.fileExists(atPath: plistURL.path) {
            try? plist.write(to: plistURL, atomically: true, encoding: .utf8)
            let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
            p.arguments = ["bootstrap", "gui/\(getuid())", plistURL.path]
            try? p.run()
        }
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 255)/255, green: Double((hex >> 8) & 255)/255, blue: Double(hex & 255)/255)
    }
}

// Barra de rolagem fininha e invisível: overlay que só aparece enquanto rola e some ao parar.
struct ThinScrollView<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        ScrollView {
            content.background(ThinScrollerInstaller())
        }
    }
}

private struct ThinScrollerInstaller: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { Self.configure(view) }
        return view
    }
    func updateNSView(_ view: NSView, context: Context) {
        DispatchQueue.main.async { Self.configure(view) }
    }
    private static func configure(_ view: NSView) {
        var current: NSView? = view
        while let v = current, !(v is NSScrollView) { current = v.superview }
        guard let scroll = current as? NSScrollView else { return }
        scroll.scrollerStyle = .overlay
        scroll.autohidesScrollers = true
        scroll.verticalScroller?.controlSize = .small
        scroll.horizontalScroller?.controlSize = .small
    }
}

enum Theme {
    static let background = Color(hex: 0x101820)
    static let panel = Color(hex: 0x19242E)
    static let panelLight = Color(hex: 0x202E39)
    static let line = Color(hex: 0x30414D)
    static let text = Color(hex: 0xE7EDE9)
    static let muted = Color(hex: 0x94A8B2)
    static let accent = Color(hex: 0x7CD6BD)
    static let gold = Color(hex: 0xE8C15A)
}

/// Visual CRT de teste sobre a cena: scanlines, grade RGB
/// (aperture grille), brilho quente e vinheta leve. Fica só
/// sobre o viewport, sem capturar clique; balões e placas
/// continuam legíveis porque a camada é leve.
private struct CRTOverlay: View {
    var intensity: Double
    var body: some View {
        Canvas { context, size in
            let k = max(0, min(1, intensity))
            // Scanlines horizontais
            var y: CGFloat = 0
            while y < size.height {
                context.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 1)),
                             with: .color(.black.opacity(0.22 * k)))
                y += 3
            }
            // Grade RGB vertical (aperture grille)
            let stripes: [Color] = [.red, .green, .blue]
            var x: CGFloat = 0
            var i = 0
            while x < size.width {
                context.fill(Path(CGRect(x: x, y: 0, width: 1, height: size.height)),
                             with: .color(stripes[i % 3].opacity(0.05 * k)))
                x += 3
                i += 1
            }
            // Brilho quente no centro (bloom suave simulado)
            let glow = Gradient(colors: [Color.white.opacity(0.07 * k), .clear])
            context.fill(Path(CGRect(origin: .zero, size: size)),
                         with: .radialGradient(glow,
                                               center: CGPoint(x: size.width/2, y: size.height/2),
                                               startRadius: 0,
                                               endRadius: max(size.width, size.height) * 0.75))
            // Vinheta leve nas bordas
            let vignette = Gradient(colors: [.clear, Color.black.opacity(0.34 * k)])
            context.fill(Path(CGRect(origin: .zero, size: size)),
                         with: .radialGradient(vignette,
                                               center: CGPoint(x: size.width/2, y: size.height/2),
                                               startRadius: min(size.width, size.height) * 0.42,
                                               endRadius: max(size.width, size.height) * 0.78))
        }
        .allowsHitTesting(false)
    }
}

/// Tooltip próprio do app: o .help nativo demora/não aparece.
/// Surge rápido sobre o botão com o nome da função.
private struct FastTooltip: ViewModifier {
    let text: String
    @State private var hovering = false
    @State private var shown = false
    func body(content: Content) -> some View {
        content
            .onHover { inside in
                hovering = inside
                if inside {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                        if hovering { withAnimation(.easeOut(duration: 0.12)) { shown = true } }
                    }
                } else {
                    shown = false
                }
            }
            .overlay(alignment: .top) {
                if shown {
                    Text(text)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.text)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(Theme.panelLight, in: RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.line, lineWidth: 1))
                        .shadow(color: .black.opacity(0.45), radius: 6, y: 2)
                        .fixedSize()
                        .offset(y: -30)
                        .allowsHitTesting(false)
                        .zIndex(100)
                }
            }
            .zIndex(shown ? 100 : 0)
    }
}

extension View {
    func fastTooltip(_ text: String) -> some View {
        modifier(FastTooltip(text: text))
    }
}

private struct PixelMark: View {
    var body: some View {
        Canvas { context, size in
            let rows = [
                "................",
                "..TTTTTTTTTTTT..",
                ".TTBBBBBBBBBBTT.",
                ".TBBGGGBBGGGBBT.",
                ".TBBGAGBBGAGBBT.",
                ".TBBGGGBBGGGBBT.",
                ".TBBBBBBBBBBBBT.",
                ".TBBCCBBBBCCBBT.",
                ".TBCDDCBB CDDCT.",
                ".TBCDDCBB CDDCT.",
                ".TBBCCBBBBCCBBT.",
                ".TTFFFFFFFFFFTT.",
                "..TFFFFFFFFFFT..",
                "...TTTTTTTTTT...",
                "................",
                "................"
            ]
            let palette: [Character: Color] = [
                "T": Color(hex: 0x77CFB8), "B": Color(hex: 0x264B54),
                "G": Color(hex: 0x6EB1C1), "A": Color(hex: 0xD8D9A6),
                "C": Color(hex: 0xD9A475), "D": Color(hex: 0x775546),
                "F": Color(hex: 0x477C76)
            ]
            let s = min(size.width,size.height)/16
            for (y,row) in rows.enumerated() {
                for (x,ch) in row.enumerated() {
                    if let c = palette[ch] {
                        context.fill(Path(CGRect(x: CGFloat(x)*s,y: CGFloat(y)*s,width: s,height: s)), with: .color(c))
                    }
                }
            }
        }
        .frame(width: 40,height: 40)
        .accessibilityHidden(true)
    }
}

struct AgentAvatar: View {
    let appearance: Int
    /// Cor de identidade do agente: roupa, fundo e borda do ícone.
    var identityColor: UInt32? = nil
    /// Só na barra lateral e só em tarefa real: bonequinho vivo,
    /// piscando e mexendo de leve. Standby/NPC fica estático.
    var animated = false
    var animationSeed = 0

    var body: some View {
        Group {
            if animated {
                TimelineView(.periodic(from: .now, by: 0.15)) { timeline in
                    avatarCanvas(at: timeline.date)
                }
            } else {
                avatarCanvas(at: nil)
            }
        }
    }

    private func avatarCanvas(at date: Date?) -> some View {
        let base = AgentAppearanceStyle.style(appearance)
        let style = AgentAppearanceStyle(shirt: identityColor ?? base.shirt, hair: base.hair,
                                         skin: base.skin, pants: base.pants, female: base.female,
                                         hairStyle: base.hairStyle, accessory: base.accessory)
        let c = Color(hex: style.shirt)
        // Movimento discreto em passos de pixel: pisca de tempos em
        // tempos, olha para os lados e mexe o ombro de leve. A semente
        // dessincroniza um agente do outro.
        let t = date.map {
            $0.timeIntervalSinceReferenceDate + Double(abs(animationSeed % 97)) * 0.37
        } ?? 0
        let blinking = date != nil
            && t.truncatingRemainder(dividingBy: 3.7) < 0.18
        let gaze: CGFloat = date == nil ? 0
            : (sin(t * 0.9) > 0.55 ? 0.7 : (sin(t * 0.9) < -0.55 ? -0.7 : 0))
        let bob: CGFloat = date != nil && sin(t * 2.2) > 0.35 ? -0.45 : 0
        let headSway = gaze * 0.35
        return Canvas { context, size in
            // Ícone da cintura para cima, centralizado: mostra y 0–24
            // do desenho (cabeça inteira até a cintura), sem pernas.
            let s = size.height / 24
            let offsetX = size.width / 2 - 12.5 * s
            func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ hex: UInt32) {
                context.fill(Path(CGRect(x: offsetX + x * s, y: y * s,
                                         width: w * s, height: h * s)),
                             with: .color(Color(hex: hex)))
            }
            rect(8, 23, 4, 6, style.pants); rect(13, 23, 4, 6, style.pants)
            if style.female { rect(6, 20 + bob, 13, 5, style.shirt) }
            rect(7, 15 + bob, 11, 10, 0x304253)
            rect(8, 15 + bob, 9, 8, style.shirt)
            rect(6, 16 + bob, 2, 7, style.shirt); rect(17, 16 + bob, 2, 7, style.shirt)
            rect(10 + headSway * 0.5, 13, 5, 3, style.skin)
            rect(7 + headSway, 5, 11, 9, style.hair)
            rect(8 + headSway, 7, 10, 7, style.skin)
            rect(7 + headSway, 4, 10, 3, style.hair); rect(6 + headSway, 6, 12, 3, style.hair)
            if blinking {
                rect(11 + headSway + gaze, 11, 1, 1, 0x302D38)
                rect(15 + headSway + gaze, 11, 1, 1, 0x302D38)
            } else {
                rect(11 + headSway + gaze, 10, 1, 2, 0x302D38)
                rect(15 + headSway + gaze, 10, 1, 2, 0x302D38)
            }
            switch style.hairStyle {
            case 1: rect(9 + headSway, 2, 2, 3, style.hair); rect(13 + headSway, 2, 2, 3, style.hair)
            case 2: rect(6 + headSway, 8, 2, 9, style.hair); rect(17 + headSway, 8, 2, 8, style.hair)
            case 3: rect(10 + headSway, 1, 5, 4, style.hair)
            case 4: rect(5 + headSway, 4, 14, 5, style.hair); rect(6 + headSway, 8, 2, 5, style.hair); rect(17 + headSway, 8, 2, 5, style.hair)
            default: break
            }
            switch style.accessory {
            case 1: rect(9 + headSway, 9, 8, 1, 0x394552)
            case 2: rect(6 + headSway, 8, 2, 5, 0x374B57); rect(17 + headSway, 8, 2, 5, 0x374B57)
            case 3: rect(11, 15 + bob, 2, 7, 0xA83E3E)
            case 4: rect(10 + headSway, 3, 5, 2, 0xE57C7C)
            default: break
            }
        }
        .frame(width: 36, height: 36)
        .background(c.opacity(0.30), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(c.opacity(0.75), lineWidth: 1.5))
    }
}


/// Objeto de mesa nos detalhes: o mesmo desenho pixel art da
/// cena (OfficeArt.object), pequeno e discreto, à esquerda da
/// descrição. Recorte fixo da área onde o objeto é desenhado
/// no canvas 110x90, sem o respiro transparente em volta.
private struct DeskObjectMark: View {
    let object: DeskObject
    var body: some View {
        let cg = OfficeArt.object("deskobj-\(object.rawValue)").cgImage()
        let cropped = cg.cropping(to: CGRect(x: 18, y: 14, width: 76, height: 74)) ?? cg
        Image(nsImage: NSImage(cgImage: cropped, size: NSSize(width: 76, height: 74)))
            .interpolation(.none)
            .resizable()
            .scaledToFit()
            .frame(width: 30, height: 29)
            .accessibilityHidden(true)
    }
}

private struct StatusDot: View {
    var active = true
    var body: some View {
        Circle().fill(active ? Theme.accent : Color(hex: 0xE5B676))
            .frame(width: 7,height: 7)
            .shadow(color: (active ? Theme.accent : .clear).opacity(0.5), radius: 4)
    }
}

/// Pontinho ao lado da engrenagem na barra lateral. Em atividade
/// real (tarefa/pauta em andamento, nunca NPC/standby) ele pulsa,
/// indicando que o agente está trabalhando; parado, fica estático.
private struct SidebarActivityDot: View {
    let color: Color
    var pulsing = false
    var diameter: CGFloat = 9
    var strokeColor: Color = Color.white.opacity(0.35)

    var body: some View {
        Group {
            if pulsing {
                TimelineView(.periodic(from: .now, by: 0.08)) { timeline in
                    dot(at: timeline.date)
                }
            } else {
                dot(at: nil)
            }
        }
    }

    private func dot(at date: Date?) -> some View {
        // Pulso suave de ~1,2s: o halo expande e some enquanto o
        // miolo respira de leve, sem mexer no layout do cartão.
        let phase: Double = date.map {
            ($0.timeIntervalSinceReferenceDate / 1.2).truncatingRemainder(dividingBy: 1)
        } ?? 0
        let wave = date == nil ? 0 : (sin(phase * 2 * .pi) + 1) / 2
        return ZStack {
            if date != nil {
                Circle()
                    .stroke(color.opacity(0.55 * (1 - wave)), lineWidth: 1.5)
                    .frame(width: diameter, height: diameter)
                    .scaleEffect(1 + 0.9 * wave)
            }
            Circle().fill(color)
                .frame(width: diameter, height: diameter)
                .overlay(Circle().stroke(strokeColor, lineWidth: 1))
                .scaleEffect(1 + 0.18 * wave)
                .shadow(color: color.opacity(date == nil ? 0 : 0.35 + 0.4 * wave),
                        radius: 3 + 3 * wave)
        }
        .frame(width: diameter, height: diameter)
    }
}


/// Ditado por microfone, modelo do Lume: reconhecimento de fala
/// nativo do macOS (gratuito), pt-BR, no aparelho quando suporta.
/// Um campo por vez; o texto entra no campo, editável antes de enviar.
@MainActor
final class DictationManager: ObservableObject {
    static let shared = DictationManager()
    @Published private(set) var recordingFieldID: UUID?
    @Published var errorMessage = ""
    private let engine = AVAudioEngine()
    private var recognizer: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var baseText = ""
    private var apply: ((String) -> Void)?

    var isRecording: Bool { recordingFieldID != nil }

    func toggle(fieldID: UUID, currentText: String,
                apply: @escaping (String) -> Void) {
        if recordingFieldID == fieldID { stop(); return }
        stop()
        errorMessage = ""
        Task { await start(fieldID: fieldID, currentText: currentText, apply: apply) }
    }

    private func start(fieldID: UUID, currentText: String,
                       apply: @escaping (String) -> Void) async {
        let speechOK = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status == .authorized)
            }
        }
        guard speechOK else {
            errorMessage = "Reconhecimento de fala não autorizado. Libere em Ajustes do Sistema > Privacidade e Segurança > Reconhecimento de Fala."
            return
        }
        let micOK = await AVCaptureDevice.requestAccess(for: .audio)
        guard micOK else {
            errorMessage = "Microfone não autorizado. Libere em Ajustes do Sistema > Privacidade e Segurança > Microfone."
            return
        }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "pt-BR")),
              recognizer.isAvailable else {
            errorMessage = "Reconhecimento de fala em português indisponível neste Mac agora."
            return
        }
        self.recognizer = recognizer
        self.baseText = currentText
        self.apply = apply
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        if recognizer.supportsOnDeviceRecognition {
            request.requiresOnDeviceRecognition = true
        }
        self.request = request
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0 else {
            errorMessage = "Nenhum microfone encontrado."
            return
        }
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            request.append(buffer)
        }
        engine.prepare()
        do { try engine.start() } catch {
            errorMessage = "Não consegui abrir o microfone: \(error.localizedDescription)"
            input.removeTap(onBus: 0)
            return
        }
        recordingFieldID = fieldID
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            Task { @MainActor in
                guard let self, self.recordingFieldID == fieldID else { return }
                if let result {
                    let heard = result.bestTranscription.formattedString
                    let joined = self.baseText.isEmpty ? heard
                        : self.baseText + (self.baseText.hasSuffix(" ") || self.baseText.hasSuffix("\n") ? "" : " ") + heard
                    self.apply?(joined)
                    if result.isFinal { self.stop() }
                }
                if error != nil { self.stop() }
            }
        }
    }

    func stop() {
        guard recordingFieldID != nil || engine.isRunning else { return }
        recordingFieldID = nil
        request?.endAudio()
        engine.inputNode.removeTap(onBus: 0)
        if engine.isRunning { engine.stop() }
        task?.cancel()
        task = nil
        request = nil
        apply = nil
    }
}

/// Campo multilinha estilo chat: Shift+Enter pula linha sem enviar;
/// Enter sozinho envia/confirma (quando há onSubmit) ou pula linha.
/// O campo cresce com as linhas até o teto, depois rola por dentro.
struct MultilineTextField: View {
    let placeholder: String
    @Binding var text: String
    var minLines: Int = 2
    var maxLines: Int = 5
    var monospaced: Bool = false
    var onSubmit: (() -> Void)? = nil
    @State private var fieldID = UUID()
    @ObservedObject private var dictation = DictationManager.shared

    private var height: CGFloat {
        let wrapped = text.split(separator: "\n", omittingEmptySubsequences: false)
            .reduce(0) { $0 + max(1, Int(ceil(Double($1.count) / 58.0))) }
        let lines = min(max(wrapped, minLines), maxLines)
        return CGFloat(lines) * 17 + 14
    }

    private var isDictating: Bool { dictation.recordingFieldID == fieldID }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
        ZStack(alignment: .topLeading) {
            MultilineTextView(text: $text, monospaced: monospaced, onSubmit: onSubmit)
            if text.isEmpty {
                Text(placeholder)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.muted)
                    .padding(.leading, 5).padding(.top, 8)
                    .allowsHitTesting(false)
            }
        }
        .frame(height: height)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7)
            .stroke(isDictating ? Color(hex: 0xE57C7C) : Color.white.opacity(0.18),
                    lineWidth: isDictating ? 1.5 : 1))
        .overlay(alignment: .bottomTrailing) {
            Button {
                dictation.toggle(fieldID: fieldID, currentText: text) { text = $0 }
            } label: {
                Image(systemName: isDictating ? "stop.circle.fill" : "mic.fill")
                    .font(.system(size: 15))
                    .foregroundStyle(isDictating ? Color(hex: 0xE57C7C) : Theme.muted)
                    .padding(6)
            }
            .buttonStyle(.plain)
            .help(isDictating ? "Parar ditado" : "Ditar por áudio (microfone)")
            .accessibilityLabel(isDictating ? "Parar ditado" : "Ditar por áudio")
        }
        if isDictating {
            Text("Ouvindo… fale, o texto entra no campo. Toque no parar quando terminar.")
                .font(.system(size: 10)).foregroundStyle(Color(hex: 0xE57C7C))
        } else if !dictation.errorMessage.isEmpty {
            Text(dictation.errorMessage)
                .font(.system(size: 10)).foregroundStyle(Color(hex: 0xE5B676))
                .fixedSize(horizontal: false, vertical: true)
        }
        }
    }
}

private struct MultilineTextView: NSViewRepresentable {
    @Binding var text: String
    var monospaced: Bool
    var fontSize: CGFloat = 13
    var onSubmit: (() -> Void)?

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.scrollerStyle = .overlay
        scroll.autohidesScrollers = true
        scroll.verticalScroller?.controlSize = .small
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        let textView = NSTextView()
        textView.delegate = context.coordinator
        textView.isRichText = false
        textView.allowsUndo = true
        textView.drawsBackground = false
        textView.font = monospaced
            ? .monospacedSystemFont(ofSize: fontSize - 1, weight: .regular)
            : .systemFont(ofSize: fontSize)
        textView.textColor = .labelColor
        textView.insertionPointColor = .labelColor
        textView.textContainerInset = NSSize(width: 4, height: 6)
        textView.isHorizontallyResizable = false
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.string = text
        scroll.documentView = textView
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = scroll.documentView as? NSTextView else { return }
        // Não sobrescreve durante composição de acento/cedilha (tecla morta):
        // a tela atualiza sem parar e apagaria o caractere em formação.
        if textView.hasMarkedText() { return }
        if textView.string != text {
            // Mudança vinda de fora (ditado, limpar campo): preserva
            // o cursor/seleção onde estavam, só limitando ao novo
            // tamanho — nunca joga o cursor para o fim.
            let selection = textView.selectedRange()
            let length = (text as NSString).length
            textView.string = text
            let location = min(selection.location, length)
            textView.setSelectedRange(NSRange(
                location: location,
                length: min(selection.length, length - location)))
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: MultilineTextView
        init(_ parent: MultilineTextView) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            // Acento/cedilha em composição (tecla morta): não empurra
            // para o binding ainda. Atualizar o estado no meio da
            // composição redesenha a tela e o cursor pula para o fim;
            // o texto entra quando o caractere se confirma.
            if textView.hasMarkedText() { return }
            parent.text = textView.string
        }

        func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            // Com acento em composição, a tecla confirma o caractere, não envia.
            if textView.hasMarkedText() { return false }
            guard commandSelector == #selector(NSResponder.insertNewline(_:)) else { return false }
            let shift = NSApp.currentEvent?.modifierFlags.contains(.shift) ?? false
            if shift || parent.onSubmit == nil {
                textView.insertNewlineIgnoringFieldEditor(nil)
                return true
            }
            parent.onSubmit?()
            return true
        }
    }
}

struct OfficeView: View {
    @ObservedObject var store: OfficeStore
    /// Teste de visual CRT na cena, lembrado entre aberturas.
    @AppStorage("crtEnabled") private var crtEnabled = true
    @AppStorage("crtIntensity") private var crtIntensity = 0.55
    @State private var editorTarget: AgentEditorTarget?
    @State private var showingImages = false
    @State private var showingNotificationSettings = false
    @State private var confirmDelete = false
    @State private var showingTaskForm = false
    @State private var taskInstruction = ""
    @State private var showingReferencePath = false
    @State private var taskReferences: [TaskReference] = []
    @State private var referencePathDraft = ""
    @State private var pendingReference: TaskReference?
    @State private var showingMeetingForm = false
    @State private var redoMeeting: MeetingTask?
    @State private var showingAPIs = false
    @State private var showingPasteKeys = false
    /// Ordem de abertura dos painéis: o último aberto fica na
    /// frente dos anteriores, em todo o app.
    @State private var panelZ: [String: Double] = [:]
    @State private var panelCounter: Double = 10
    private func bringPanelToFront(_ name: String) {
        panelCounter += 1
        panelZ[name] = panelCounter
    }
    private func z(_ name: String) -> Double { panelZ[name] ?? 1 }
    @State private var showingLibrary = false
    @State private var showingSkills = false
    @State private var showingModels = false
    @State private var showingSettings = false
    @State private var showingRemoteInfo = false
    @State private var publishingRelay = false
    @State private var pairingCopied = false
    @AppStorage("updateRepo") private var updateRepo = "corevostartup/officeagents"
    @AppStorage("updateAuto") private var updateAuto = true
    @AppStorage("updateLastCheck") private var updateLastCheck: Double = 0
    @State private var updateTokenDraft = ""
    @State private var updateStatus = ""
    @State private var updateTokenSaved = false
    @State private var updateTokenCheck = ""
    @State private var updateReadyPath = ""
    @State private var updatePhase = ""
    private func setUpdatePhase(_ phase: String) {
        updatePhase = phase
        LauncherController.shared.showUpdate(phase)
    }
    private static let githubTokenID = UUID(uuidString: "6F1CE000-0000-4000-8000-000000000001")!
    private static let cloudflareTokenID = UUID(uuidString: "6F1CE000-0000-4000-8000-000000000002")!
    @State private var cfTokenDraft = ""
    @State private var cfTokenSaved = false
    @State private var cfStatus = ""
    @AppStorage("remoteActive") private var remoteActive = false
    /// Tela da Empresa: dashboard de setores para Diretor e CEO.
    @State private var showingCompanyDashboard = false
    @State private var highlightedSectorID: String?
    @State private var pautaShowingLog = false
    @State private var showingFiscalEditor = false
    @State private var showingTIEditor = false
    @State private var selectedTIRoundID: UUID?
    @State private var selectedFiscalRoundID: UUID?
    @State private var selectedCEOReportID: UUID?
    @State private var ceoMissionDraft = ""
    @State private var ceoDashboardVisible = false
    @State private var sidebarDropTargetID: UUID?
    @State private var editingCompanyName = false
    @State private var companyNameDraft = ""
    @State private var showingNewCompany = false
    @State private var showingRemoteCompany = false
    @AppStorage("remoteCompanyAddress") private var remoteCompanyAddress = ""
    @AppStorage("remoteCompanyName") private var remoteCompanyName = ""
    @AppStorage("remoteUserName") private var remoteUserName = ""
    @AppStorage("remoteRelayURL") private var remoteRelayURL = ""
    @AppStorage("remotePairingCode") private var remotePairingCode = ""
    @ObservedObject private var relay = RemoteRelay.shared
    @State private var newCompanyName = ""
    @State private var newCompanyRoomKinds: Set<AgentRoom> = [.marketing, .financeiro, .design]
    @State private var showingCompanyRooms = false
    @State private var roomToRemove: CompanyRoom?
    @State private var roomNameDrafts: [UUID: String] = [:]
    @State private var companyToDelete: CompanyProfile?
    @State private var ataToDelete: MeetingTask?
    @State private var taskFilter = "Todas"
    @State private var showingFlowForm = false
    @State private var showingFlows = false
    /// Detalhes do fluxo aberto (clique no cartão/etapa/selo).
    @State private var expandedFlowIDs: Set<UUID> = []
    @State private var insertAfterStep: Int?
    @State private var insertStepText = ""
    @State private var insertStepAgentID: UUID?
    /// Dependências por etapa do formulário (índice -> etapas).
    @State private var flowDepends: [Int: Set<Int>] = [:]
    @State private var editStepID: UUID?
    @State private var editStepText = ""
    @State private var editStepAgentID: UUID?
    @State private var editStepMessage: String?
    @State private var flowDetailsID: UUID?
    @State private var flowDetailsStepID: UUID?
    @State private var flowRoutineOn = false
    /// Nome do fluxo (opcional): vazio = sistema nomeia pelas etapas.
    @State private var flowNameDraft = ""
    /// Programação da rotina: todo dia ou dias marcados, e os
    /// horários de cada execução no dia (quantas vezes por dia).
    @State private var flowRoutineEveryDay = true
    @State private var flowRoutineTimes: [Date] = [Date()]
    @State private var flowRoutineWeekdays: Set<Int> = []
    /// Rotina existente sendo editada (nil = fluxo novo).
    @State private var editingFlowRoutineID: UUID?
    @State private var flowPickerTarget: String?
    @State private var flowPickerSearch = ""
    @State private var flowDrafts: [(agentID: UUID?, text: String,
                                    reserves: Set<UUID>, pautaOn: Bool,
                                    pauta: Set<UUID>, scheduled: Bool,
                                    startTime: Date)] =
        [(nil, "", [], false, [], false, Date()),
         (nil, "", [], false, [], false, Date())]
    @State private var copiedTaskID: UUID?
    @State private var copiedConclusionID: UUID?
    @State private var expandedRequestTaskID: UUID?
    @State private var copiedCEOMissionID: UUID?
    /// Detalhes/log da tarefa aberta (agente + tarefa), ao vivo.
    @State private var taskDetailsAgentID: UUID?
    @State private var taskDetailsTaskID: UUID?
    @State private var extraInstructionTaskID: UUID?
    @State private var extraInstructionText = ""
    @State private var userInfoDraft = ""
    @State private var feedbackDraft = ""
    @State private var feedbackRounds = 2
    @State private var feedbackNotice = ""
    /// Barra lateral recolhida: só as figurinhas. Lembrado ao reabrir.
    @AppStorage("sidebarCollapsed") private var sidebarCollapsed = false

    private var selected: ActorState? { store.actors.first { $0.id == store.selectedID } }

    /// Atas/pautas em andamento, para o selo ao lado do AO VIVO.
    private var activeMeetings: [MeetingTask] {
        store.meetings.filter { !$0.isFinished }
    }

    /// Um fluxo (cadeia de etapas) com o estado verdadeiro dele:
    /// rodando de verdade, pausado, aguardando permissão/horário
    /// ou aguardando começar. Alimenta o selo ao lado do AO VIVO,
    /// o indicador no botão Fluxo e o cartão no painel de Fluxo.
    private struct FlowProgress {
        let id: UUID
        let steps: [(agent: Agent, task: AgentTask)]
        /// Índice da etapa atual: a que executa, ou a primeira
        /// que ainda não terminou.
        var currentIndex: Int {
            if let running = steps.firstIndex(where: { $0.task.status == .running }) {
                return running
            }
            return steps.firstIndex(where: {
                $0.task.status == .pending
            }) ?? max(steps.count - 1, 0)
        }
        var current: (agent: Agent, task: AgentTask)? {
            steps.indices.contains(currentIndex) ? steps[currentIndex] : nil
        }
        var total: Int { steps.first?.task.flowTotal ?? steps.count }
        var stepNumber: Int { current?.task.flowStep ?? (currentIndex + 1) }
        var isActive: Bool {
            steps.contains { $0.task.status == .pending || $0.task.status == .running }
        }
        var isRunning: Bool { steps.contains { $0.task.status == .running } }
        var isPaused: Bool { steps.contains { $0.task.flowPaused == true } }
        var doneCount: Int { steps.filter { $0.task.status == .done }.count }
        /// Nome do fluxo: o da rotina, quando nasceu de uma
        /// (registrado no log da primeira etapa); senão o título
        /// da primeira etapa, como o painel já mostrava.
        var name: String {
            if let given = steps.first?.task.flowName,
               !given.trimmingCharacters(in: .whitespaces).isEmpty {
                return given
            }
            if let log = steps.first?.task.log?.first?.text,
               let start = log.range(of: "rotina \""),
               let end = log.range(of: "\"", range: start.upperBound..<log.endIndex) {
                return String(log[start.upperBound..<end.lowerBound])
            }
            return steps.first?.task.title ?? "Fluxo"
        }
        var startedAt: Date? { steps.first?.task.createdAt }
    }

    /// Todos os fluxos agrupados por cadeia, etapas em ordem.
    private var allFlows: [FlowProgress] {
        let entries: [(agent: Agent, task: AgentTask)] = store.actors.flatMap { actor in
            actor.agent.tasks.filter { $0.flowID != nil }
                .map { (agent: actor.agent, task: $0) }
        }
        return Dictionary(grouping: entries) { $0.task.flowID! }
            .map { id, group in
                FlowProgress(id: id, steps: group.sorted {
                    ($0.task.flowStep ?? 0, $0.task.createdAt)
                        < ($1.task.flowStep ?? 0, $1.task.createdAt)
                })
            }
            .sorted { ($0.startedAt ?? .distantPast) > ($1.startedAt ?? .distantPast) }
    }

    /// Fluxos ainda vivos (etapa pendente ou executando), os que
    /// executam primeiro. Terminou, sai daqui sozinho.
    private var activeFlows: [FlowProgress] {
        allFlows.filter(\.isActive)
            .sorted { ($0.isRunning ? 0 : 1, $1.startedAt ?? .distantPast)
                < ($1.isRunning ? 0 : 1, $0.startedAt ?? .distantPast) }
    }

    /// Estado declarado do fluxo, sem fingir que roda: só
    /// "em andamento" com etapa executando de verdade.
    private func flowStateLabel(_ flow: FlowProgress) -> String {
        if flow.isRunning {
            return flow.isPaused ? "em andamento · pausado após esta etapa"
                                 : "em andamento"
        }
        if flow.isPaused { return "pausado" }
        if let current = flow.current,
           store.pendingPermission?.taskID == current.task.id {
            return "aguardando sua permissão"
        }
        if let current = flow.current, let hour = current.task.flowStartHour {
            let calendar = Calendar.current
            let scheduled = calendar.date(
                bySettingHour: hour, minute: current.task.flowStartMinute ?? 0,
                second: 0, of: Date()) ?? Date()
            if Date() < scheduled {
                return String(format: "aguardando horário das %02d:%02d",
                              hour, current.task.flowStartMinute ?? 0)
            }
        }
        return "aguardando para começar"
    }

    private func flowElapsedLabel(_ flow: FlowProgress) -> String? {
        guard let startedAt = flow.startedAt else { return nil }
        let minutes = max(Int(Date().timeIntervalSince(startedAt) / 60), 0)
        if minutes < 1 { return "agora há pouco" }
        if minutes < 60 { return "há \(minutes) min" }
        return "há \(minutes / 60)h\(String(format: "%02d", minutes % 60))"
    }

    /// Participantes das atas em andamento, sem repetir quem está
    /// em mais de uma, na ordem em que entraram.
    private var activeMeetingParticipants: [Agent] {
        var seen = Set<UUID>()
        var result: [Agent] = []
        for meeting in activeMeetings {
            for id in meeting.participantIDs where !seen.contains(id) {
                if let agent = store.actors.first(where: { $0.id == id })?.agent {
                    seen.insert(id)
                    result.append(agent)
                }
            }
        }
        return result
    }

    var body: some View {
        ZStack {
            // Navegador em segundo plano: com o painel fechado, as
            // páginas continuam vivas na hierarquia, atrás da tela,
            // para o trabalho do agente não pausar nem cancelar.
            // Abrir/fechar o painel é decisão do Diretor.
            if !store.browserPanelVisible {
                ZStack {
                    ForEach(store.browserTabs) { tab in
                        BrowserWebView(store: store, tab: tab)
                    }
                }
                .frame(width: 980, height: 680)
                .clipped()
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            VStack(spacing: 0) {
                header
                missingKeysBanner
                Rectangle().fill(Theme.line).frame(height: 1)
                HStack(alignment: .top, spacing: 18) {
                    sidebar.frame(width: sidebarCollapsed ? 58 : 232)
                        .animation(.easeInOut(duration: 0.2), value: sidebarCollapsed)
                    workspace.frame(maxWidth: .infinity,maxHeight: .infinity)
                }
                .padding(20)
            }
            .background(Theme.background)

            // Painéis internos gerais à esquerda deslizando.
            // Configurações do agente ficam no workspace, de lado
            // como os detalhes dele.
            Group {
                if showingMeetingForm {
                    MeetingForm(store: store) { showingMeetingForm = false }.centeredPanel()
                }
                if let meeting = redoMeeting {
                    MeetingForm(store: store, redoOf: meeting) { redoMeeting = nil }.centeredPanel()
                }
                if showingPasteKeys {
                    PasteKeysView(store: store) { showingPasteKeys = false }.leftSlidingPanel()
                }
                if showingFiscalEditor {
                    FiscalEditor(config: store.fiscalConfig, onTestNow: {
                        showingFiscalEditor = false
                        store.fiscalizeNow()
                    }) { config in
                        store.updateFiscalConfig(config)
                        showingFiscalEditor = false
                    } onCancel: { showingFiscalEditor = false }
                    .centeredPanel()
                }
                if showingTIEditor {
                    FiscalEditor(config: store.tiConfig, ownerName: "TI",
                                 title: "Sala de TI",
                                 subtitle: "O TI é rotina do sistema, sem IA: testa as APIs de verdade e confere skills ativas, instruções e vínculos, no período que você definir ou na hora pelo teste manual.",
                                 onTestNow: {
                                     showingTIEditor = false
                                     store.verifyTINow()
                                 }) { config in
                        store.updateTIConfig(config)
                        showingTIEditor = false
                    } onCancel: { showingTIEditor = false }
                    .centeredPanel()
                }
            }
            .animation(.easeInOut(duration: 0.3), value: showingMeetingForm)
            .animation(.easeInOut(duration: 0.3), value: redoMeeting?.id)
            .animation(.easeInOut(duration: 0.3), value: showingPasteKeys)
            .animation(.easeInOut(duration: 0.3), value: showingFiscalEditor)
            .animation(.easeInOut(duration: 0.3), value: showingTIEditor)
            .animation(.easeInOut(duration: 0.25),
                       value: store.directorPanelVisible)

            if let request = store.pendingPermission {
                permissionCard(request)
            }
            if let question = store.pendingQuestion {
                questionCard(question)
            }
            if let meetingID = store.pendingMeetingID,
               let meeting = store.meetings.first(where: { $0.id == meetingID }) {
                meetingPermissionCard(meeting)
            }
            if store.pendingFiscalPermission {
                fiscalPermissionCard
            }
            if store.pendingTIPermission {
                tiPermissionCard
            }
            if store.pendingCEOPermission {
                ceoPermissionCard
            }
        }
        .background(Theme.background)
        .foregroundStyle(Theme.text)
        .preferredColorScheme(.dark)
        .onChange(of: store.meetingPanelID) { _, newID in
            // Pauta em andamento abre no Log ao vivo; Ata abre no documento.
            if let newID, let meeting = store.meetings.first(where: { $0.id == newID }) {
                pautaShowingLog = !meeting.isFinished
            }
            userInfoDraft = ""
            feedbackDraft = ""
            feedbackNotice = ""
            feedbackRounds = 2
        }
        .sheet(isPresented: $showingImages) {
            ImagesGalleryView(store: store) { showingImages = false }
        }
        .sheet(isPresented: $store.browserPanelVisible) {
            BrowserPanelView(store: store) { store.browserPanelVisible = false }
        }
        .sheet(isPresented: $store.driveSetupVisible) {
            DriveSetupView(store: store)
        }
        .confirmationDialog("Remover este agente?", isPresented: $confirmDelete, titleVisibility: .visible) {
            if let selected {
                Button("Remover \(selected.agent.name)", role: .destructive) { store.remove(selected.id) }
            }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("O agente será removido do escritório e da lista salva.")
        }
        .confirmationDialog("Permitir acesso à referência?", isPresented: Binding(
            get: { pendingReference != nil },
            set: { if !$0 { pendingReference = nil } }), titleVisibility: .visible) {
            if let ref = pendingReference {
                Button("Permitir acesso") {
                    var granted = ref
                    granted.granted = true
                    taskReferences.append(granted)
                    pendingReference = nil
                }
                Button("Não permitir", role: .cancel) { pendingReference = nil }
            }
        } message: {
            if let ref = pendingReference {
                Text("O agente poderá ver \(ref.kind == "pasta" ? "a listagem e textos desta pasta" : ref.kind == "imagem" ? "esta imagem" : "o conteúdo deste arquivo"): \(ref.path). Sem permitir, ele não acessa nada dela.")
            }
        }
        .confirmationDialog("Excluir este documento?", isPresented: Binding(
            get: { ataToDelete != nil },
            set: { if !$0 { ataToDelete = nil } }), titleVisibility: .visible) {
            if let ata = ataToDelete {
                Button("Excluir Ata e log", role: .destructive) {
                    store.deleteMeeting(ata.id)
                    ataToDelete = nil
                }
            }
            Button("Cancelar", role: .cancel) { ataToDelete = nil }
        } message: {
            Text("A Ata e todo o histórico da conversa serão apagados. Não dá para desfazer.")
        }
        .sheet(isPresented: $showingNewCompany) {
            newCompanySheet
        }
        .onReceive(Timer.publish(every: 5, on: .main, in: .common).autoconnect()) { _ in if relay.isHost { publishRemoteSnapshot() } }
        .sheet(isPresented: $showingRemoteCompany) {
            remoteCompanySheet
        }
        .confirmationDialog("Remover esta sala?", isPresented: Binding(
            get: { roomToRemove != nil },
            set: { if !$0 { roomToRemove = nil } }), titleVisibility: .visible) {
            if let room = roomToRemove {
                let occupants = store.agents(inRoom: room.id)
                if occupants.isEmpty {
                    Button("Remover \(room.name)", role: .destructive) {
                        store.removeCompanyRoom(room.id, movingAgentsTo:
                            RoomOption(id: "principal", label: "Escritório principal",
                                       room: .principal, roomID: nil))
                        roomToRemove = nil
                    }
                } else {
                    ForEach(store.roomOptions.filter { $0.roomID != room.id && $0.room != .ceo }) { option in
                        Button("Mover \(occupants.map(\.name).joined(separator: ", ")) para \(option.label)") {
                            store.removeCompanyRoom(room.id, movingAgentsTo: option)
                            roomToRemove = nil
                        }
                    }
                }
                Button("Cancelar", role: .cancel) { roomToRemove = nil }
            }
        } message: {
            if let room = roomToRemove {
                let occupants = store.agents(inRoom: room.id)
                Text(occupants.isEmpty
                     ? "A sala \(room.name) sai da planta desta empresa. Dá para adicionar de novo quando quiser."
                     : "Quem está em \(room.name) precisa ir para outra sala. Escolha o destino — ninguém se perde.")
            }
        }
        .confirmationDialog("Excluir empresa?", isPresented: Binding(
            get: { companyToDelete != nil },
            set: { if !$0 { companyToDelete = nil } }), titleVisibility: .visible) {
            if let company = companyToDelete {
                Button("Excluir \(company.name)", role: .destructive) {
                    store.deleteCompany(company.id)
                    companyToDelete = nil
                }
            }
            Button("Cancelar", role: .cancel) { companyToDelete = nil }
        } message: {
            if let company = companyToDelete {
                Text("Agentes, tarefas, Atas, APIs, Skills, configurações e chaves do cofre de \(company.name) serão apagados. Os arquivos dela no Drive dos agentes NÃO serão apagados. Não dá para desfazer.")
            }
        }
        .alert("Empresas", isPresented: Binding(
            get: { !store.companyNotice.isEmpty },
            set: { if !$0 { store.companyNotice = "" } })) {
            Button("Entendi", role: .cancel) { store.companyNotice = "" }
        } message: {
            Text(store.companyNotice)
        }
    }


    /// Catálogo modular: usuário só clica nas salas que precisa.
    private func roomKindToggle(_ kind: AgentRoom, selected: Binding<Set<AgentRoom>>) -> some View {
        let isOn = selected.wrappedValue.contains(kind)
        return Button {
            if isOn { selected.wrappedValue.remove(kind) }
            else { selected.wrappedValue.insert(kind) }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                Text(kind.rawValue).font(.system(size: 12, weight: .semibold))
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(isOn ? Theme.accent.opacity(0.22) : Theme.panelLight,
                        in: Capsule())
            .overlay(Capsule().stroke(isOn ? Theme.accent : Theme.line, lineWidth: 1))
            .foregroundStyle(Theme.text)
        }
        .buttonStyle(.plain)
    }

    private var mandatoryRoomsText: some View {
        Text("Sempre presentes: principal de convivência (café, descanso e mesinhas), reuniões, Fiscal, TI, Enfermaria, Diretor e CEO.")
            .font(.system(size: 11)).foregroundStyle(Theme.muted)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// Abre o catálogo modular. Botão visível ao lado do nome da
    /// empresa e na tela da Empresa — antes só existia dentro do
    /// menu do seletor, escondido demais para ser encontrado.
    private func openCompanyRooms() {
        roomNameDrafts = Dictionary(uniqueKeysWithValues:
            store.companyRooms.map { ($0.id, $0.name) })
        showingCompanyDashboard = false
        showingCompanyRooms = true
    }

    /// Botão rotulado das salas modulares, sempre visível.
    private var companyRoomsButton: some View {
        Button { openCompanyRooms() } label: {
            Label("Setores", systemImage: "square.grid.2x2.fill")
                .font(.system(size: 12, weight: .semibold))
        }
        .buttonStyle(ChromeButton())
        .help("Adicionar, remover e renomear os setores desta empresa")
    }

    /// Obrigatórias como lista marcada, não só texto corrido.
    private var mandatoryRoomsList: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Obrigatórias — sempre nesta empresa")
                .font(.system(size: 12, weight: .bold))
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 8)],
                      alignment: .leading, spacing: 8) {
                ForEach(["Principal de convivência", "Reuniões", "Fiscal",
                         "TI", "Enfermaria", "Diretor", "CEO"], id: \.self) { name in
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(Theme.accent)
                        Text(name).font(.system(size: 12, weight: .semibold))
                    }
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .background(Theme.accent.opacity(0.14), in: Capsule())
                    .overlay(Capsule().stroke(Theme.accent.opacity(0.5), lineWidth: 1))
                }
            }
            Text("Principal de convivência é onde ficam café, descanso e mesinhas.")
                .font(.system(size: 11)).foregroundStyle(Theme.muted)
        }
    }

    func publishRemoteSnapshot() {
        let agents: [[String: Any]] = store.actors.map { actor in
            let running = actor.agent.tasks.first { $0.status == .running }
            return ["name": actor.agent.name,
                    "function": actor.agent.declaredFunction,
                    "state": running.map { "executando: \($0.title)" } ?? "ocioso/standby"]
        }
        let tasks: [[String: Any]] = store.actors.flatMap { actor in
            actor.agent.tasks.suffix(20).map { t in
                ["agent": actor.agent.name, "title": t.title,
                 "status": t.status.rawValue,
                 "flow": t.flowID != nil ? "etapa \(t.flowStep ?? 0)/\(t.flowTotal ?? 0)" : ""]
            }
        }
        relay.publish(["company": store.companyName, "agents": agents, "tasks": tasks])
    }

    /// Empresa remota: assistir e decidir numa empresa que roda
    /// em outro computador (ex.: Mac Mini). Conexão em breve;
    /// endereço fica salvo para quando ligar.
    private var remoteCompanySheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            AppPanelHeader(icon: "antenna.radiowaves.left.and.right",
                           title: "Empresa remota",
                           subtitle: "Acesse uma empresa que roda em outro computador: você assiste em tempo real e toma decisões daqui, os agentes trabalham lá. A mesma empresa pode ser acessada de vários computadores ao mesmo tempo.") {
                showingRemoteCompany = false
            }
            TextField("Seu nome de usuário (obrigatório)", text: $remoteUserName)
                .textFieldStyle(AppTextFieldStyle())
            Text("Na empresa física aparece quem está ao vivo: esse nome é exibido lá enquanto você estiver conectado.")
                .font(.system(size: 11)).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            TextField("Nome (ex.: Mac Mini)", text: $remoteCompanyName)
                .textFieldStyle(AppTextFieldStyle())
            TextField("Endereço do relay Cloudflare (https://…workers.dev)", text: $remoteRelayURL)
                .textFieldStyle(AppTextFieldStyle())
            HStack {
                TextField("Código de pareamento", text: $remotePairingCode)
                    .textFieldStyle(AppTextFieldStyle())
                Button("Gerar código") {
                    remotePairingCode = String(UUID().uuidString.prefix(12)).lowercased()
                }
            }
            Text("Relay gratuito no Cloudflare (Workers Free): o código do servidor fica na pasta relay do projeto, com instruções de cadastro. Gerar código novo revoga o antigo. O app só envia quando o estado muda; a cota é gerenciada pelo dono da conta.")
                .font(.system(size: 11)).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            Text("Estado: \(relay.status)")
                .font(.system(size: 11, weight: .semibold))
            if !relay.viewers.isEmpty {
                Text("Ao vivo agora: \(relay.viewers.joined(separator: ", "))")
                    .font(.system(size: 11)).foregroundStyle(Theme.muted)
            }
            if let company = relay.mirror["company"] as? String {
                Text("Espelho: \(company) · \((relay.mirror["agents"] as? [[String: Any]])?.count ?? 0) agentes · \((relay.mirror["tasks"] as? [[String: Any]])?.count ?? 0) tarefas")
                    .font(.system(size: 11)).foregroundStyle(Theme.muted)
                ForEach(Array(((relay.mirror["agents"] as? [[String: Any]]) ?? []).enumerated()), id: \.offset) { _, a in
                    Text("• \(a["name"] as? String ?? "?") — \(a["state"] as? String ?? "")")
                        .font(.system(size: 11))
                }
            }
            HStack {
                Button("Publicar esta empresa") {
                    relay.connect(relay: remoteRelayURL, code: remotePairingCode,
                                  name: remoteUserName, host: true)
                    publishRemoteSnapshot()
                }.disabled(remoteUserName.isEmpty)
                Button("Assistir empresa remota") {
                    relay.connect(relay: remoteRelayURL, code: remotePairingCode,
                                  name: remoteUserName, host: false)
                }.disabled(remoteUserName.isEmpty)
                Button("Desconectar") { relay.disconnect(); relay.status = "desconectado" }
                Spacer()
                Button("Fechar") { showingRemoteCompany = false }
                    .buttonStyle(ChromeButton(primary: true))
            }
        }
        .padding(22)
        .frame(width: 480)
        .appPanel()
    }

    /// Criar empresa escolhendo as salas modulares dela.
    private var newCompanySheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            AppPanelHeader(icon: "building.2.fill", title: "Nova empresa",
                           subtitle: "Nasce zerada, sem agentes. Clique nos setores que ela precisa; a planta se monta sozinha e dá para mudar depois em Setores.") {
                showingNewCompany = false
            }
            TextField("Nome da empresa", text: $newCompanyName)
                .textFieldStyle(AppTextFieldStyle())
            mandatoryRoomsText
            Text("Setores").font(.system(size: 12, weight: .bold))
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 8)],
                      alignment: .leading, spacing: 8) {
                ForEach(AgentRoom.optionalCatalog) { kind in
                    roomKindToggle(kind, selected: $newCompanyRoomKinds)
                }
            }
            HStack {
                Spacer()
                Button("Cancelar") { showingNewCompany = false }
                    .buttonStyle(ChromeButton())
                Button("Criar e entrar") {
                    store.createCompany(name: newCompanyName,
                                        roomKinds: Array(newCompanyRoomKinds))
                    showingNewCompany = false
                }
                .buttonStyle(ChromeButton(primary: true))
            }
        }
        .padding(22)
        .frame(width: 540)
        .appPanel()
    }

    /// Configurações da empresa: adicionar, remover e renomear
    /// salas modulares. Remover com agentes pergunta o destino.
    private var companyRoomsPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            AppPanelHeader(icon: "square.grid.2x2.fill",
                           title: "Setores de \(store.companyName)",
                           subtitle: "Empresa modular: adicione os setores que precisa, renomeie ou remova. A planta se reorganiza na hora.") {
                showingCompanyRooms = false
            }
            ThinScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    mandatoryRoomsList
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Setores modulares nesta empresa")
                            .font(.system(size: 12, weight: .bold))
                        if store.companyRooms.isEmpty {
                            Text("Nenhuma sala modular ainda. Adicione abaixo.")
                                .font(.system(size: 11)).foregroundStyle(Theme.muted)
                        }
                        ForEach(store.companyRooms) { room in
                            HStack(spacing: 8) {
                                TextField(room.kind.rawValue, text: Binding(
                                    get: { roomNameDrafts[room.id] ?? room.name },
                                    set: { roomNameDrafts[room.id] = $0 }))
                                    .textFieldStyle(AppTextFieldStyle())
                                    .onSubmit {
                                        store.renameCompanyRoom(room.id,
                                            name: roomNameDrafts[room.id] ?? room.name)
                                    }
                                Text(room.kind.rawValue)
                                    .font(.system(size: 10)).foregroundStyle(Theme.muted)
                                let count = store.agents(inRoom: room.id).count
                                Text(count == 0 ? "vazia" : "\(count) agente(s)")
                                    .font(.system(size: 10)).foregroundStyle(Theme.muted)
                                Button {
                                    store.renameCompanyRoom(room.id,
                                        name: roomNameDrafts[room.id] ?? room.name)
                                } label: { Image(systemName: "checkmark") }
                                    .buttonStyle(ChromeButton())
                                    .help("Salvar nome da sala")
                                Button(role: .destructive) {
                                    roomToRemove = room
                                } label: { Image(systemName: "trash") }
                                    .buttonStyle(ChromeButton())
                                    .help("Remover sala")
                            }
                        }
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Adicionar setor — catálogo pré-pronto").font(.system(size: 12, weight: .bold))
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 8)],
                                  alignment: .leading, spacing: 8) {
                            ForEach(AgentRoom.optionalCatalog.filter { kind in
                                !store.companyRooms.contains { $0.kind == kind }
                            }) { kind in
                                Button {
                                    store.addCompanyRoom(kind: kind)
                                    roomNameDrafts = Dictionary(uniqueKeysWithValues:
                                        store.companyRooms.map { ($0.id, $0.name) })
                                } label: {
                                    HStack(spacing: 6) {
                                        Image(systemName: "plus.circle.fill")
                                        Text(kind.rawValue)
                                            .font(.system(size: 12, weight: .semibold))
                                    }
                                    .padding(.horizontal, 10).padding(.vertical, 7)
                                    .background(Theme.panelLight, in: Capsule())
                                    .overlay(Capsule().stroke(Theme.line, lineWidth: 1))
                                    .foregroundStyle(Theme.text)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(.trailing, 4)
            }
        }
        .padding(14)
        .frame(maxWidth: 500, maxHeight: .infinity, alignment: .topLeading)
        .appPanel()
    }

    /// Escolher referência no Finder; depois abre a telinha de
    /// permissão de acesso daquele arquivo/pasta.
    private func pickReference() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Anexar"
        panel.message = "Escolha a imagem, arquivo ou pasta de referência para o agente"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        pendingReference = makeReference(url: url)
    }

    private func proposeReferencePath() {
        let raw = referencePathDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return }
        var path = raw
        if path.hasPrefix("~/") {
            path = FileManager.default.homeDirectoryForCurrentUser.path
                + String(path.dropFirst(1))
        }
        pendingReference = makeReference(url: URL(fileURLWithPath: path))
        referencePathDraft = ""
    }

    private func makeReference(url: URL) -> TaskReference {
        var isDir: ObjCBool = false
        _ = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
        let ext = url.pathExtension.lowercased()
        let kind = isDir.boolValue ? "pasta"
            : ["png","jpg","jpeg","gif","webp","heic"].contains(ext) ? "imagem"
            : "arquivo"
        return TaskReference(path: url.path, name: url.lastPathComponent,
                             kind: kind, granted: false)
    }

    private func openEditor(_ agent: Agent? = nil) {
        // Folha por item: o formulário nasce já com o agente escolhido
        // (com isPresented + estado separado, o primeiro clique abria
        // vazio e só o segundo mostrava as configurações).
        editorTarget = agent.map(AgentEditorTarget.edit) ?? .new
    }

    private func permissionLine(_ label: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label.uppercased())
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(Theme.muted)
            Text(text)
                .font(.system(size: 13))
                .fixedSize(horizontal: false, vertical: true)
        }
    }


    @State private var questionAnswerDraft = ""

    private func questionCard(_ q: UserQuestion) -> some View {
        ZStack {
            Color.black.opacity(0.45).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 12) {
                Label("\(q.agentName) pergunta", systemImage: "questionmark.bubble.fill")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(q.agentColorHex.map { Color(hex: $0) } ?? Theme.accent)
                Text(q.question)
                    .font(.system(size: 14))
                    .fixedSize(horizontal: false, vertical: true)
                if !q.options.isEmpty {
                    HStack(spacing: 8) {
                        ForEach(q.options, id: \.self) { option in
                            Button(option) { store.answerQuestion(option) }
                                .buttonStyle(.plain)
                                .font(.system(size: 12, weight: .bold))
                                .padding(.horizontal, 12).padding(.vertical, 7)
                                .background(Theme.accent, in: RoundedRectangle(cornerRadius: 8))
                                .foregroundStyle(.black)
                        }
                    }
                }
                HStack(spacing: 8) {
                    TextField("Responder…", text: $questionAnswerDraft)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit {
                            let answer = questionAnswerDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !answer.isEmpty {
                                questionAnswerDraft = ""
                                store.answerQuestion(answer)
                            }
                        }
                    Button("Responder") {
                        let answer = questionAnswerDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !answer.isEmpty {
                            questionAnswerDraft = ""
                            store.answerQuestion(answer)
                        }
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .bold))
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(Theme.panelLight, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.line, lineWidth: 1))
                }
                HStack(spacing: 8) {
                    Button("Ignorar, decida sozinho") {
                        store.answerQuestion("Ignore e decida sozinho.")
                    }
                    Button("Decida sozinho nesta tarefa") {
                        store.answerQuestion("__autonomo_tarefa__")
                    }
                    Button("Decida sozinho neste fluxo") {
                        store.answerQuestion("__autonomo_fluxo__")
                    }
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.muted)
                Text("Só esta tarefa espera. O resto da empresa segue trabalhando.")
                    .font(.system(size: 10)).foregroundStyle(Theme.muted)
            }
            .padding(18)
            .frame(width: 440)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.line, lineWidth: 1))
            .shadow(color: .black.opacity(0.4), radius: 18, y: 6)
        }
        .zIndex(1000)
    }

    private func permissionCard(_ request: PermissionRequest) -> some View {
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 14) {
                Label(request.title, systemImage: request.command.isEmpty
                      ? "hand.raised.fill" : "terminal.fill")
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                    .fixedSize(horizontal: false, vertical: true)
                if !request.purpose.isEmpty {
                    // Cartão claro de cara: quem pede, para quê,
                    // por quê, comando exato e efeito de negar.
                    HStack(spacing: 7) {
                        Circle()
                            .fill(Color(hex: request.agentColorHex ?? 0xE5B676))
                            .frame(width: 10, height: 10)
                        Text(request.agentName)
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(Color(hex: request.agentColorHex ?? 0xE5B676))
                        if !request.agentFunction.isEmpty {
                            Text("· \(request.agentFunction)")
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.muted)
                        }
                    }
                    permissionLine("Para quê", request.purpose)
                    if !request.reason.isEmpty {
                        permissionLine("Por quê", request.reason)
                    }
                    if !request.command.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("COMANDO EXATO")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(Theme.muted)
                            Text(request.command)
                                .font(.system(size: 12, design: .monospaced))
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Theme.panelLight,
                                            in: RoundedRectangle(cornerRadius: 8))
                        }
                    }
                    if !request.denyEffect.isEmpty {
                        permissionLine("Se negar", request.denyEffect)
                    }
                } else {
                    Text(request.detail)
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if request.allowAlways {
                    Text("\"Permitir para sempre\" vale só para esta ação deste agente. Dá para revogar nas configurações dele.")
                        .font(.system(size: 11)).foregroundStyle(Theme.muted)
                } else {
                    Text("Esta ação sempre pede permissão na hora.")
                        .font(.system(size: 11)).foregroundStyle(Theme.muted)
                }
                HStack(spacing: 10) {
                    Button("Negar") { store.resolvePermission(allow: false, always: false) }
                        .buttonStyle(ChromeButton())
                    Spacer()
                    if request.allowAlways {
                        Button("Permitir para sempre") { store.resolvePermission(allow: true, always: true) }
                            .buttonStyle(ChromeButton())
                    }
                    Button("Permitir") { store.resolvePermission(allow: true, always: false) }
                        .buttonStyle(ChromeButton(primary: true))
                        .keyboardShortcut(.defaultAction)
                }
            }
            .padding(22)
            .frame(width: 500)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(Theme.line, lineWidth: 1))
            .shadow(color: .black.opacity(0.4), radius: 24, y: 10)
        }
    }


    /// Aviso de chaves faltando no cofre, com o botão de autorizar na
    /// tela principal (não escondido na tela API).
    @ViewBuilder
    private var missingKeysBanner: some View {
        if !store.agentsMissingKeys.isEmpty {
            HStack(spacing: 12) {
                Image(systemName: "key.slash.fill").foregroundStyle(Color(hex: 0xE5B676))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Sem chave no cofre: \(store.agentsMissingKeys.joined(separator: ", ")). Os modelos não respondem até trazer as chaves salvas.")
                        .font(.system(size: 12, weight: .semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Cole as chaves direto no cofre do app, sem senha nenhuma — o botão Pegar chave abre a página de cada provedor.")
                        .font(.system(size: 11)).foregroundStyle(Theme.muted)
                    if !store.legacyKeysNotice.isEmpty {
                        Text(store.legacyKeysNotice).font(.system(size: 11)).foregroundStyle(Theme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 6) {
                    Button { showingPasteKeys = true } label: {
                        Label("Colar chaves no cofre (sem senha)", systemImage: "key.fill")
                    }
                    .buttonStyle(ChromeButton(primary: true))
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 10)
            .background(Color(hex: 0xE5B676).opacity(0.12))
        }
    }

    private var header: some View {
        HStack(spacing: 11) {
            Image("AppLogo").resizable().interpolation(.none).frame(width: 38, height: 38).clipShape(RoundedRectangle(cornerRadius: 9))
            VStack(alignment: .leading, spacing: 2) {
                Text("Office Agents").font(.system(size: 21, weight: .bold, design: .rounded))
                Text("Orquestrador de agentes").font(.system(size: 11)).foregroundStyle(Theme.muted)
            }
            Spacer()
            Button {
                store.isRunning.toggle()
            } label: {
                Image(systemName: store.isRunning ? "pause.fill" : "play.fill")
            }
            .buttonStyle(ChromeButton(topIcon: true))
            .fastTooltip(store.isRunning ? "Pausar" : "Retomar")
            .accessibilityLabel(store.isRunning ? "Pausar" : "Retomar")
            Button {
                store.tasksPanelVisible.toggle()
            } label: {
                Image(systemName: "checklist")
            }
            .buttonStyle(ChromeButton(topIcon: true))
            .fastTooltip("Tarefas")
            .accessibilityLabel("Tarefas")
            Button { showingFlows.toggle() } label: {
                Image(systemName: "arrow.triangle.branch")
            }
            .buttonStyle(ChromeButton(topIcon: true))
            .overlay(alignment: .topTrailing) {
                // Fluxo vivo acende o botão mesmo com o painel
                // fechado: ponto pulsante na cor do responsável
                // atual (estático se só aguardando/pausado) e
                // contagem quando há mais de um.
                if !activeFlows.isEmpty {
                    ZStack {
                        Circle().fill(Theme.accent)
                            .frame(width: 15, height: 15)
                        if activeFlows.count > 1 {
                            Text("\(activeFlows.count)")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(Theme.background)
                        } else if let agent = activeFlows.first?.current?.agent {
                            Circle()
                                .fill(Color(hex: agent.identityColor.hex))
                                .frame(width: 7, height: 7)
                        }
                    }
                    .offset(x: 4, y: -4)
                    .allowsHitTesting(false)
                }
            }
            .fastTooltip(activeFlows.isEmpty ? "Fluxo"
                : activeFlows.map {
                    "\($0.name) — etapa \($0.stepNumber) de \($0.total), \(flowStateLabel($0))"
                  }.joined(separator: "\n"))
            .accessibilityLabel(activeFlows.isEmpty ? "Fluxo"
                : "Fluxo, \(activeFlows.count) em andamento")
            Button { showingMeetingForm = true } label: {
                Image(systemName: "person.3.fill")
            }
            .buttonStyle(ChromeButton(topIcon: true))
            .fastTooltip("Pautas")
            .accessibilityLabel("Pautas")
            Button {
                store.atasPanelVisible.toggle()
            } label: {
                Image(systemName: "doc.text.fill")
            }
            .buttonStyle(ChromeButton(topIcon: true))
            .fastTooltip("Atas")
            .accessibilityLabel("Atas")
            Button { showingImages = true } label: {
                Image(systemName: "photo.on.rectangle.angled")
            }
            .buttonStyle(ChromeButton(topIcon: true))
            .fastTooltip("Imagens")
            .accessibilityLabel("Imagens")
            Button { showingAPIs = true } label: {
                Image(systemName: "key.fill")
            }
            .buttonStyle(ChromeButton(topIcon: true))
            .fastTooltip("API")
            .accessibilityLabel("API")
            Button { showingSkills = true } label: {
                Image(systemName: "wand.and.stars")
            }
            .buttonStyle(ChromeButton(topIcon: true))
            .fastTooltip("Skills")
            .accessibilityLabel("Skills")
            Button { showingModels = true } label: {
                Image(systemName: "cpu")
            }
            .buttonStyle(ChromeButton(topIcon: true))
            .fastTooltip("Modelos")
            .accessibilityLabel("Modelos")
            Button {
                store.infirmaryPanelVisible.toggle()
            } label: {
                Image(systemName: "cross.case.fill")
            }
            .buttonStyle(ChromeButton(topIcon: true))
            .fastTooltip("Enfermaria")
            .accessibilityLabel("Enfermaria")
            Button {
                store.fiscalPanelVisible.toggle()
            } label: {
                Image(systemName: "checkmark.shield.fill")
            }
            .buttonStyle(ChromeButton(topIcon: true))
            .fastTooltip("Fiscal")
            .accessibilityLabel("Fiscal")
            Button {
                store.tiPanelVisible.toggle()
            } label: {
                Image(systemName: "server.rack")
            }
            .buttonStyle(ChromeButton(topIcon: true))
            .fastTooltip("TI")
            .accessibilityLabel("TI")
            Button {
                store.ceoPanelVisible.toggle()
            } label: {
                Image(systemName: "briefcase.fill")
            }
            .buttonStyle(ChromeButton(topIcon: true))
            .fastTooltip("CEO")
            .accessibilityLabel("CEO")
            Button { store.directorPanelVisible = true } label: {
                Image(systemName: "laptopcomputer")
            }
            .buttonStyle(ChromeButton(topIcon: true))
            .fastTooltip("Diretor")
            .accessibilityLabel("Diretor")
            Button {
                if !store.openBrainInObsidian() {
                    store.brainPanelVisible = true
                }
            } label: {
                Image(systemName: "brain.head.profile")
            }
            .buttonStyle(ChromeButton(topIcon: true))
            .fastTooltip("Cérebro — grafo no Obsidian")
            .accessibilityLabel("Cérebro")
            Button { store.browserPanelVisible = true } label: {
                ZStack(alignment: .bottom) {
                    Image(systemName: "globe")
                    if !store.browsingAgents.isEmpty {
                        BrowsingDots(agents: store.browsingAgents)
                            .offset(y: 7)
                    }
                }
            }
            .buttonStyle(ChromeButton(topIcon: true))
            .fastTooltip(store.browsingAgents.isEmpty ? "Navegador"
                         : "Navegador — \(store.browsingAgents.map(\.name).joined(separator: ", ")) navegando")
            .accessibilityLabel(store.browsingAgents.isEmpty ? "Navegador"
                                : "Navegador, \(store.browsingAgents.map(\.name).joined(separator: ", ")) navegando")
            Button { showingSettings = true } label: {
                Image(systemName: "gearshape.fill")
            }
            .buttonStyle(ChromeButton(topIcon: true))
            .fastTooltip("Configurações")
            .accessibilityLabel("Configurações")
            Button {
                store.notificationsPanelVisible.toggle()
                if store.notificationsPanelVisible {
                    store.detailsVisible = false
                    store.atasPanelVisible = false
                    store.fiscalPanelVisible = false
                    store.tiPanelVisible = false
                    store.meetingPanelID = nil
                }
            } label: {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: store.unreadNotificationCount > 0
                          ? "bell.badge.fill" : "bell.fill")
                    if store.unreadNotificationCount > 0 {
                        Text("\(store.unreadNotificationCount)")
                            .font(.system(size: 9, weight: .bold))
                            .padding(.horizontal, 4).padding(.vertical, 1)
                            .background(Color(hex: 0xE57C7C), in: Capsule())
                            .foregroundStyle(.white)
                            .offset(x: 8, y: -8)
                    }
                }
            }
            .buttonStyle(ChromeButton(topIcon: true))
            .fastTooltip("Notificações")
            .accessibilityLabel("Notificações, \(store.unreadNotificationCount) não lidas")
            Button { openEditor() } label: {
                Label("Adicionar agente", systemImage: "plus")
            }
            .buttonStyle(ChromeButton(primary: true, topPrimary: true))
            .keyboardShortcut("n", modifiers: .command)
        }
        .padding(.leading, 20)
        .padding(.trailing, 20)
        .frame(height: 66)
        .background(Theme.panel)
    }

    private var sidebarToggle: some View {
        Button { sidebarCollapsed.toggle() } label: {
            Image(systemName: sidebarCollapsed ? "chevron.right" : "chevron.left")
                .font(.system(size: 11, weight: .bold))
                .frame(width: 24, height: 24)
                .background(Theme.panelLight, in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .help(sidebarCollapsed ? "Expandir agentes" : "Recolher agentes")
    }

    /// Testar agentes: só ícone, ao lado do número de agentes.
    private var testAgentsButton: some View {
        Button { store.testAllAgents() } label: {
            Image(systemName: store.testingAllAgents ? "hourglass" : "stethoscope")
                .font(.system(size: 11, weight: .bold))
                .frame(width: 24, height: 24)
                .background(Theme.panelLight, in: RoundedRectangle(cornerRadius: 6))
                .foregroundStyle(Theme.accent)
        }
        .buttonStyle(.plain)
        .disabled(store.testingAllAgents || store.actors.isEmpty)
        .opacity(store.testingAllAgents ? 0.6 : 1)
        .help("Testar agentes: teste mínimo em cada um — ativo, offline ou cota expirada")
        .accessibilityLabel("Testar agentes")
    }

    /// Segunda linha do cartão: modelo curto + estado, numa
    /// linha só. O cartão inteiro tem no máximo 2 linhas.
    private func sidebarStatus(_ actor: ActorState) -> (text: String, color: Color) {
        let model = actor.agent.activeModel.map {
            $0.displayName.split(separator: "/").last.map(String.init) ?? $0.displayName
        } ?? "sem modelo"
        if store.agentTestingIDs.contains(actor.id) {
            return ("\(model) · testando…", Theme.accent)
        }
        if store.isQuotaResting(actor.id) {
            return ("\(model) · cota esgotada", Color(hex: 0xE8C97A))
        }
        if store.isAgentOffline(actor.id) {
            return ("\(model) · offline", Color(hex: 0xE57C7C))
        }
        if let result = store.agentTestResults[actor.id] {
            if result.hasPrefix("Ativo") {
                // Ativo só com prova dentro da validade; vencida,
                // o cartão diz isso em vez de fingir que está no ar.
                return store.isModelProofFresh(actor.id)
                    ? ("\(model) · ativo ✓", Theme.accent)
                    : ("\(model) · prova vencida", Color(hex: 0xE8C97A))
            }
            if result.hasPrefix("Não respondeu") {
                return ("\(model) · não respondeu no teste", Color(hex: 0xE8C97A))
            }
            if result.hasPrefix("Sem cota") {
                return ("\(model) · sem cota", Color(hex: 0xE8C97A))
            }
            if result.hasPrefix("Chave recusada") {
                return ("\(model) · chave recusada", Color(hex: 0xE57C7C))
            }
        }
        return (model, Theme.muted)
    }


    /// Tarefa real em andamento anima o bonequinho da barra lateral.
    /// Standby e atividade de NPC (café, caminhada, espera) não contam.
    private func sidebarElapsed(_ actor: ActorState) -> String {
        guard let task = actor.agent.tasks.first(where: {
            $0.status == .running }) else { return "" }
        let seconds = max(0, Int(Date().timeIntervalSince(task.createdAt)))
        if seconds < 60 { return " · há \(seconds)s" }
        return " · há \(seconds / 60)min"
    }

    private func sidebarAgentIsWorking(_ actor: ActorState) -> Bool {
        actor.executingTask
            || actor.agent.tasks.contains(where: { $0.status == .running })
            || store.meetings.contains(where: {
                !$0.isFinished && $0.status == .running
                    && $0.participantIDs.contains(actor.id)
            })
    }

    private var sidebar: some View {
        VStack(alignment: sidebarCollapsed ? .center : .leading, spacing: 14) {
            if sidebarCollapsed {
                VStack(spacing: 6) {
                    Text("AGENTES").font(.system(size: 8, weight: .bold, design: .monospaced)).tracking(0.4)
                        .lineLimit(1).minimumScaleFactor(0.7)
                    // Recolhida: expandir e testar agentes lado a lado,
                    // não empilhados.
                    HStack(spacing: 4) {
                        sidebarToggle
                        testAgentsButton
                    }
                }.foregroundStyle(Theme.muted)
            } else {
                HStack(spacing: 6) {
                    Text("AGENTES").font(.system(size: 11, weight: .bold, design: .monospaced)).tracking(1.6)
                    Spacer()
                    Text("\(store.actors.count)").font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Theme.panelLight, in: Capsule())
                    testAgentsButton
                    sidebarToggle
                }.foregroundStyle(Theme.muted)
            }
            ThinScrollView {
                VStack(spacing: 8) {
                    ForEach(store.actors) { actor in
                        HStack(spacing: 6) {
                            Button {
                                // Clicar de novo no mesmo agente fecha os detalhes.
                                if store.selectedID == actor.id && store.detailsVisible {
                                    store.detailsVisible = false
                                    store.detailsTaskFocus = false
                                    if store.detailsReturnToTasks {
                                        store.detailsReturnToTasks = false
                                        store.tasksPanelVisible = true
                                    }
                                } else {
                                    store.detailsReturnToTasks = false
                                    store.detailsTaskFocus = false
                                    store.selectedID = actor.id
                                    store.detailsVisible = true
                                }
                            } label: {
                                if sidebarCollapsed {
                                    AgentAvatar(appearance: actor.agent.appearance, identityColor: actor.agent.identityColor.hex, animated: sidebarAgentIsWorking(actor), animationSeed: actor.id.hashValue)
                                        .overlay(alignment: .bottomTrailing) {
                                            if sidebarAgentIsWorking(actor) {
                                                SidebarActivityDot(color: Color(hex: actor.agent.identityColor.hex),
                                                                   pulsing: true,
                                                                   diameter: 10, strokeColor: Theme.panel)
                                                    .offset(x: 3, y: 3)
                                            }
                                        }
                                        .contentShape(Rectangle())
                                } else {
                                HStack(spacing: 9) {
                                    AgentAvatar(appearance: actor.agent.appearance, identityColor: actor.agent.identityColor.hex, animated: sidebarAgentIsWorking(actor), animationSeed: actor.id.hashValue)
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 5) {
                                            Text(actor.agent.name).font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.text)
                                                .lineLimit(1)
                                            if actor.agent.isCEO {
                                                Text("CEO").font(.system(size: 9, weight: .bold, design: .monospaced))
                                                    .padding(.horizontal, 6).padding(.vertical, 2)
                                                    .background(Color(hex: actor.agent.identityColor.hex).opacity(0.3), in: Capsule())
                                                    .foregroundStyle(Color(hex: actor.agent.identityColor.hex))
                                            }
                                            if !actor.agent.declaredFunction.trimmingCharacters(in: .whitespaces).isEmpty {
                                                Text(actor.agent.declaredFunction)
                                                    .font(.system(size: 10, weight: .semibold)).foregroundStyle(Color(hex: actor.agent.identityColor.hex))
                                                    .lineLimit(1).truncationMode(.tail)
                                            }
                                        }
                                        .lineLimit(1)
                                        let status = sidebarStatus(actor)
                                        Text(sidebarAgentIsWorking(actor)
                                             ? status.text + sidebarElapsed(actor)
                                             : status.text)
                                            .font(.system(size: 11, weight: .medium))
                                            .foregroundStyle(status.color)
                                            .lineLimit(1).truncationMode(.middle)
                                    }
                                    Spacer(minLength: 0)
                                    if sidebarAgentIsWorking(actor) {
                                        SidebarActivityDot(color: Color(hex: actor.agent.identityColor.hex),
                                                           pulsing: true)
                                    }
                                }
                                .contentShape(Rectangle())
                                }
                            }
                            .buttonStyle(.plain)
                            .help(sidebarCollapsed ? actor.agent.name : "")
                            if !sidebarCollapsed {
                            Button {
                                store.selectedID = actor.id
                                openEditor(actor.agent)
                            } label: {
                                Image(systemName: "gearshape.fill")
                                    .font(.system(size: 13))
                                    .foregroundStyle(Color(hex: actor.agent.identityColor.hex))
                                    .frame(width: 28, height: 28)
                                    .background(Color(hex: actor.agent.identityColor.hex).opacity(0.22), in: RoundedRectangle(cornerRadius: 7))
                            }
                            .buttonStyle(.plain)
                            .help("Configurações de \(actor.agent.name): modelos, rotinas e permissões")
                            }
                        }
                        .padding(sidebarCollapsed ? 7 : 10)
                        // Cartão todo na cor de identidade do agente:
                        // fundo tingido, faixa lateral e borda da cor.
                        .background {
                            RoundedRectangle(cornerRadius: 10).fill(Theme.panel)
                            RoundedRectangle(cornerRadius: 10)
                                .fill(Color(hex: actor.agent.identityColor.hex)
                                    .opacity(store.selectedID == actor.id ? 0.26 : 0.14))
                        }
                        .overlay(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 2)
                                .fill(Color(hex: actor.agent.identityColor.hex))
                                .frame(width: 4).padding(.vertical, 6)
                        }
                        .overlay(RoundedRectangle(cornerRadius: 10)
                            .stroke(Color(hex: actor.agent.identityColor.hex)
                                .opacity(store.selectedID == actor.id ? 0.95 : 0.55),
                                    lineWidth: store.selectedID == actor.id ? 2 : 1.5))
                        // Offline/sem comunicação: cinza, estilo desabilitado.
                        .saturation(store.isAgentOffline(actor.id) ? 0 : 1)
                        .opacity(store.isAgentOffline(actor.id) ? 0.45 : 1)
                        // Mouse sobre o agente na barra lateral: balão
                        // com o nome sobre o bonequinho dele na cena.
                        .onHover { inside in
                            if inside {
                                store.sidebarHoveredID = actor.id
                            } else if store.sidebarHoveredID == actor.id {
                                store.sidebarHoveredID = nil
                            }
                        }
                        // Arrastar para mudar a ordem; clique simples
                        // continua abrindo o agente. Vale recolhida também.
                        .draggable(actor.id.uuidString)
                        .dropDestination(for: String.self) { items, _ in
                            guard let raw = items.first,
                                  let draggedID = UUID(uuidString: raw),
                                  draggedID != actor.id else { return false }
                            store.moveAgent(draggedID, onto: actor.id)
                            sidebarDropTargetID = nil
                            return true
                        } isTargeted: { targeted in
                            sidebarDropTargetID = targeted ? actor.id : nil
                        }
                        .overlay(alignment: .top) {
                            if sidebarDropTargetID == actor.id {
                                RoundedRectangle(cornerRadius: 2)
                                    .fill(Theme.accent)
                                    .frame(height: 3)
                                    .offset(y: -5)
                            }
                        }
                        .help(sidebarCollapsed
                              ? "\(actor.agent.name) · arraste para mudar a ordem"
                              : "Clique para abrir · arraste para mudar a ordem")
                    }
                    if store.actors.isEmpty && !sidebarCollapsed {
                        Text("Adicione um agente para começar.").font(.callout).foregroundStyle(Theme.muted).padding(10)
                    }
                }
            }
            .frame(maxHeight: .infinity)
        }
    }

    /// Janela do agente à esquerda, dentro da área do escritório.
    /// Clique na cena (bonequinho/balão): nova tarefa em destaque e
    /// fila atual no topo, detalhes/configurações abaixo. Clique na
    /// barra lateral: detalhes primeiro, como antes.
    @ViewBuilder
    private var detailsPopup: some View {
        if store.detailsVisible, let selected {
            ThinScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    agentHeaderSection(selected)
                    Divider().overlay(Theme.line)
                    if store.detailsTaskFocus {
                        agentTasksSection(selected)
                        Divider().overlay(Theme.line)
                        agentInfoSection(selected)
                    } else {
                        agentInfoSection(selected)
                        Divider().overlay(Theme.line)
                        agentTasksSection(selected)
                    }
                    Divider().overlay(Theme.line)
                    agentLinksSection(selected)
                }
                .padding(13)
                .onAppear {
                    // Detalhes já abrem com a nova tarefa aberta,
                    // com a fila logo abaixo do formulário.
                    showingTaskForm = true
                }
                .onChange(of: store.selectedID) { _, _ in
                    showingTaskForm = true
                }
                .onChange(of: store.detailsTaskFocus) { _, focus in
                    if focus { showingTaskForm = true }
                }

            }
            .frame(width: 330)
            .frame(maxHeight: .infinity)
            .background(Theme.panel.opacity(0.97), in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14)
                .stroke(Color(hex: selected.agent.identityColor.hex).opacity(0.75), lineWidth: 1.5))
            .shadow(color: .black.opacity(0.45), radius: 18, y: 8)
            .padding(12)
            .transition(.move(edge: .leading).combined(with: .opacity))
        }
    }

    @ViewBuilder
    private func agentHeaderSection(_ selected: ActorState) -> some View {
        VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 9) {
                    AgentAvatar(appearance: selected.agent.appearance, identityColor: selected.agent.identityColor.hex)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(selected.agent.name).font(.system(size: 16, weight: .bold, design: .rounded))
                            if selected.agent.isCEO {
                                Text("CEO").font(.system(size: 9, weight: .bold, design: .monospaced))
                                    .padding(.horizontal, 6).padding(.vertical, 2)
                                    .background(Color(hex: selected.agent.identityColor.hex).opacity(0.3), in: Capsule())
                                    .foregroundStyle(Color(hex: selected.agent.identityColor.hex))
                            }
                        }
                        Text(store.detailsTaskFocus ? "Nova tarefa e fila" : "Detalhes e tarefas").font(.system(size: 11)).foregroundStyle(Theme.muted)
                    }
                    Spacer()
                    Button {
                        store.selectedID = selected.id
                        openEditor(selected.agent)
                    } label: {
                        Image(systemName: "gearshape.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(Color(hex: selected.agent.identityColor.hex))
                            .frame(width: 28, height: 28)
                            .background(Color(hex: selected.agent.identityColor.hex).opacity(0.22), in: RoundedRectangle(cornerRadius: 7))
                    }
                    .buttonStyle(.plain)
                    .help("Configurações de \(selected.agent.name): modelos, rotinas e permissões")
                    .accessibilityLabel("Configurações de \(selected.agent.name)")
                    Button {
                        store.detailsVisible = false
                        store.detailsTaskFocus = false
                        if store.detailsReturnToTasks {
                            store.detailsReturnToTasks = false
                            store.tasksPanelVisible = true
                        }
                    } label: {
                        Image(systemName: "xmark.circle.fill").font(.system(size: 17)).foregroundStyle(Theme.muted)
                    }
                    .buttonStyle(.plain)
                    .help(store.detailsReturnToTasks ? "Voltar para Tarefas" : "Fechar detalhes")
                }
                    HStack(spacing: 7) {
                        Circle().fill(Color(hex: selected.agent.identityColor.hex)).frame(width: 8, height: 8)
                        Text(selected.activity.rawValue).font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color(hex: selected.agent.identityColor.hex))
                    }
                    .padding(.horizontal, 9).padding(.vertical, 4)
                    .background(Color(hex: selected.agent.identityColor.hex).opacity(0.18), in: Capsule())
                    .overlay(Capsule().stroke(Color(hex: selected.agent.identityColor.hex).opacity(0.6), lineWidth: 1))
        }
    }

    @ViewBuilder
    private func agentInfoSection(_ selected: ActorState) -> some View {
        let color = Color(hex: selected.agent.identityColor.hex)
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .top, spacing: 14) {
                compactDetail("Função",
                              selected.agent.declaredFunction.trimmingCharacters(in: .whitespaces).isEmpty
                                ? "Não declarada" : selected.agent.declaredFunction,
                              color: color)
                    .frame(maxWidth: .infinity, alignment: .leading)
                compactDetail("Sala", store.roomDisplayName(for: selected.agent), color: color)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            compactDetail("Modelo ativo", selected.agent.modelLabel, color: color)
            // Só aparece com objeto escolhido de verdade: sem
            // resposta do modelo, título e descrição ficam ocultos.
            if let object = selected.agent.deskObject,
               selected.agent.deskObjectRequest?.hasPrefix("Provisório") != true {
                VStack(alignment: .leading, spacing: 1) {
                    Text("OBJETO DA MESA")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .tracking(0.8)
                        .foregroundStyle(color.opacity(0.85))
                    HStack(alignment: .center, spacing: 8) {
                        DeskObjectMark(object: object)
                        Text(selected.agent.deskObjectRequest?.isEmpty == false
                                ? selected.agent.deskObjectRequest! : object.label)
                            .font(.system(size: 12, weight: .medium))
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            HStack(alignment: .top, spacing: 14) {
                compactDetail("Rotinas",
                              selected.agent.routines.isEmpty ? "Nenhuma"
                                : selected.agent.routines.map { "\($0.title) (\($0.scheduleLabel.lowercased()))" }
                                    .joined(separator: ", "),
                              color: color)
                    .frame(maxWidth: .infinity, alignment: .leading)
                compactDetail("Tempo médio de resposta",
                              averageResponseLabel(for: selected.agent),
                              color: color)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if !selected.agent.routines.isEmpty {
                    Menu {
                        ForEach(selected.agent.routines) { routine in
                            Button(routine.title) {
                                store.runRoutineNow(agentID: selected.id, routineID: routine.id)
                            }
                        }
                    } label: {
                        Image(systemName: "play.circle.fill")
                            .font(.system(size: 15))
                            .foregroundStyle(color)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("Executar rotina agora")
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(color.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(color.opacity(0.28), lineWidth: 1))
    }

    /// Média do tempo de execução das tarefas encerradas do agente,
    /// do início registrado no log até o término (sem a espera na fila).
    private func averageResponseLabel(for agent: Agent) -> String {
        let durations: [TimeInterval] = agent.tasks.compactMap { task in
            guard !task.isCEOMissionParent,
                  task.status == .done || task.status == .failed,
                  let finishedAt = task.finishedAt else { return nil }
            let startedAt = task.log?.first {
                $0.text.hasPrefix("Execução iniciada")
            }?.at ?? task.createdAt
            let duration = finishedAt.timeIntervalSince(startedAt)
            return duration >= 0 ? duration : nil
        }
        guard !durations.isEmpty else { return "Sem tarefas concluídas" }
        let average = durations.reduce(0, +) / Double(durations.count)
        let formatted: String
        if average < 60 {
            formatted = "\(Int(average.rounded())) s"
        } else if average < 3600 {
            let minutes = Int(average) / 60
            let seconds = Int(average) % 60
            formatted = seconds == 0 ? "\(minutes) min" : "\(minutes) min \(seconds) s"
        } else {
            let hours = Int(average) / 3600
            let minutes = (Int(average) % 3600) / 60
            formatted = minutes == 0 ? "\(hours) h" : "\(hours) h \(minutes) min"
        }
        return "\(formatted) · \(durations.count) \(durations.count == 1 ? "tarefa" : "tarefas")"
    }

    private func compactDetail(_ title: String, _ value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title.uppercased())
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .tracking(0.8)
                .foregroundStyle(color.opacity(0.85))
            Text(value)
                .font(.system(size: 12, weight: .medium))
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private func agentTasksSection(_ selected: ActorState) -> some View {
        VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text(store.detailsTaskFocus ? "NOVA TAREFA E FILA ATUAL" : "TAREFAS").font(.system(size: 10, weight: .bold, design: .monospaced)).tracking(1.5).foregroundStyle(Theme.muted)
                        Spacer()
                        Button {
                            showingTaskForm.toggle()
                        } label: {
                            Label("Adicionar tarefa", systemImage: "plus.circle.fill")
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                    }
                    if showingTaskForm {
                        VStack(alignment: .leading, spacing: 8) {
                            MultilineTextField(placeholder: "Digite a tarefa para \(selected.agent.name)…",
                                               text: $taskInstruction, minLines: 2, maxLines: 5) {
                                let instruction = taskInstruction.trimmingCharacters(in: .whitespacesAndNewlines)
                                guard !instruction.isEmpty else { return }
                                store.addTask(agentID: selected.id,
                                              instruction: instruction,
                                              references: taskReferences)
                                taskInstruction = ""; taskReferences = []
                                showingReferencePath = false
                                showingTaskForm = false
                            }
                            HStack(spacing: 8) {
                                Button {
                                    pickReference()
                                } label: {
                                    Image(systemName: "paperclip")
                                }
                                .buttonStyle(ChromeButton(topIcon: true))
                                .help("Anexar imagem, arquivo ou pasta")
                                Button {
                                    withAnimation(.easeInOut(duration: 0.15)) {
                                        showingReferencePath.toggle()
                                    }
                                } label: {
                                    Image(systemName: "folder.badge.plus")
                                }
                                .buttonStyle(ChromeButton(topIcon: true))
                                .help("Adicionar caminho do Mac")
                                Spacer()
                                Button("Cancelar") {
                                    showingReferencePath = false
                                    showingTaskForm = false
                                }
                                .buttonStyle(.plain)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(Theme.muted)
                                Button("Adicionar à fila") {
                                    let instruction = taskInstruction.trimmingCharacters(in: .whitespacesAndNewlines)
                                    guard !instruction.isEmpty else { return }
                                    store.addTask(agentID: selected.id,
                                                  instruction: instruction,
                                                  references: taskReferences)
                                    taskInstruction = ""; taskReferences = []
                                    showingReferencePath = false
                                    showingTaskForm = false
                                }
                                .buttonStyle(ChromeButton(primary: true))
                                .disabled(taskInstruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            }
                            if showingReferencePath {
                                HStack(spacing: 8) {
                                    TextField("Cole um caminho do Mac (ex.: ~/Desktop/foto.png)",
                                              text: $referencePathDraft)
                                        .textFieldStyle(AppTextFieldStyle())
                                        .onSubmit {
                                            proposeReferencePath()
                                            showingReferencePath = false
                                        }
                                    Button("Confirmar") {
                                        proposeReferencePath()
                                        showingReferencePath = false
                                    }
                                    .buttonStyle(ChromeButton())
                                    .disabled(referencePathDraft
                                        .trimmingCharacters(in: .whitespaces).isEmpty)
                                }
                                .transition(.opacity.combined(with: .move(edge: .top)))
                            }
                                ForEach(taskReferences) { ref in
                                    HStack(spacing: 7) {
                                        Image(systemName: ref.kind == "imagem" ? "photo"
                                              : ref.kind == "pasta" ? "folder.fill" : "doc.fill")
                                            .foregroundStyle(Theme.accent)
                                        VStack(alignment: .leading, spacing: 0) {
                                            Text(ref.name).font(.system(size: 11, weight: .semibold))
                                                .lineLimit(1)
                                            Text(ref.granted ? "Acesso permitido · \(ref.path)"
                                                 : "Sem permissão · \(ref.path)")
                                                .font(.system(size: 10)).foregroundStyle(Theme.muted)
                                                .lineLimit(1)
                                        }
                                        Spacer()
                                        Button {
                                            taskReferences.removeAll { $0.id == ref.id }
                                        } label: { Image(systemName: "xmark.circle") }
                                        .buttonStyle(.plain)
                                        .help("Remover referência")
                                    }
                                    .padding(7)
                                    .background(Theme.panelLight, in: RoundedRectangle(cornerRadius: 8))
                                }
                            if !selected.agent.isConfigured {
                                Text("Sem modelo ativo: a tarefa fica pendente até você ativar um modelo nas configurações.")
                                    .font(.system(size: 11)).foregroundStyle(Theme.muted)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    if store.detailsTaskFocus {
                        // Fila atual: executando primeiro, depois as
                        // pendentes na ordem em que vão rodar.
                        let queue = selected.agent.tasks.filter { $0.status == .running }
                            + selected.agent.tasks.filter { $0.status == .pending }
                        if queue.isEmpty {
                            Text("Fila vazia. Adicione uma tarefa acima para este agente executar.")
                                .font(.system(size: 11)).foregroundStyle(Theme.muted)
                        }
                        ForEach(queue) { task in
                            taskRow(agent: selected.agent, task: task)
                        }
                    } else {
                        if selected.agent.tasks.isEmpty && !showingTaskForm {
                            Text("Nenhuma tarefa. Adicione uma para este agente executar.")
                                .font(.system(size: 11)).foregroundStyle(Theme.muted)
                        }
                        ForEach(Array(selected.agent.tasks.reversed().prefix(8))) { task in
                            taskRow(agent: selected.agent, task: task)
                        }
                    }
        }
    }

    @ViewBuilder
    private func agentLinksSection(_ selected: ActorState) -> some View {
        VStack(alignment: .leading, spacing: 12) {
                    Text("APIS E SKILLS").font(.system(size: 10, weight: .bold, design: .monospaced)).tracking(1.5).foregroundStyle(Theme.muted)
                    if store.apis.isEmpty && store.skills.isEmpty {
                        Text("Nenhuma API ou Skill cadastrada. Use os botões API e Skills na barra superior.")
                            .font(.system(size: 11)).foregroundStyle(Theme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(store.apis) { api in
                        Toggle(isOn: Binding(
                            get: { selected.agent.apiIDs.contains(api.id) },
                            set: { store.toggleAPI(agentID: selected.id, apiID: api.id, linked: $0) })) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text("API · \(api.name)").font(.system(size: 12, weight: .medium))
                                if api.isNarrationAPI {
                                    Text(api.isEnabled
                                         ? "áudio ativo principal — pedido sem nome usa este"
                                         : "áudio vinculado — só quando o pedido nomeia este motor")
                                        .font(.system(size: 10)).foregroundStyle(Theme.muted)
                                } else if !api.isEnabled {
                                    Text("desativada").font(.system(size: 10)).foregroundStyle(Theme.muted)
                                }
                            }
                        }
                        .toggleStyle(.checkbox)
                        .font(.system(size: 12))
                    }
                    ForEach(store.skills) { skill in
                        Toggle(isOn: Binding(
                            get: { selected.agent.skillIDs.contains(skill.id) },
                            set: { store.toggleSkill(agentID: selected.id, skillID: skill.id, assigned: $0) })) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text("Skill · \(skill.name)").font(.system(size: 12, weight: .medium))
                                if !skill.isEnabled {
                                    Text("desativada").font(.system(size: 10)).foregroundStyle(Theme.muted)
                                }
                            }
                        }
                        .toggleStyle(.checkbox)
                        .font(.system(size: 12))
                    }
                    HStack {
                        Spacer()
                        Button { confirmDelete = true } label: { Image(systemName: "trash") }
                            .buttonStyle(ChromeButton())
                            .help("Remover agente")
                    }
        }
    }



    /// Pilha de Atas: lista de documentos (uma Ata por pauta/reunião).
    @ViewBuilder
    private var atasPanel: some View {
        if store.atasPanelVisible {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "doc.text.fill").foregroundStyle(Color(hex: 0xE8C15A))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Atas").font(.system(size: 15, weight: .bold, design: .rounded))
                        Text("Documentos da sala de reuniões").font(.system(size: 11)).foregroundStyle(Theme.muted)
                    }
                    Spacer()
                    Button { showingMeetingForm = true } label: {
                        Label("Nova pauta", systemImage: "plus.circle.fill")
                    }
                    .buttonStyle(ChromeButton(primary: true))
                    Button { store.atasPanelVisible = false } label: {
                        Image(systemName: "xmark.circle.fill").font(.system(size: 17)).foregroundStyle(Theme.muted)
                    }
                    .buttonStyle(.plain)
                }
                Divider().overlay(Theme.line)
                ThinScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        if store.meetings.isEmpty {
                            Text("Nenhuma Ata ainda. Crie uma pauta em Pautas: ao concluir, o documento final fica guardado nesta pilha, sobre a mesa de reuniões.")
                                .font(.system(size: 12)).foregroundStyle(Theme.muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        ForEach(store.meetings) { meeting in
                            Button {
                                store.atasPanelVisible = false
                                store.meetingPanelID = meeting.id
                                pautaShowingLog = !meeting.isFinished
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 6) {
                                        Image(systemName: "doc.text").foregroundStyle(Theme.accent)
                                        Text(meeting.title)
                                            .font(.system(size: 12, weight: .semibold))
                                            .foregroundStyle(Theme.text)
                                            .lineLimit(2)
                                            .multilineTextAlignment(.leading)
                                        Spacer(minLength: 0)
                                        Text(meeting.isFinished ? meeting.ataStatusLabel
                                             : "● " + meeting.ataStatusLabel
                                                + (meeting.currentPhase.map { " · \($0)" } ?? ""))
                                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                                            .foregroundStyle(meeting.status == .done ? Theme.accent : Color(hex: 0xE5B676))
                                            .padding(.horizontal, 6).padding(.vertical, 2)
                                            .background(Theme.panel, in: Capsule())
                                        if meeting.isFinished {
                                            Button { ataToDelete = meeting } label: {
                                                Image(systemName: "trash").font(.system(size: 11))
                                            }
                                            .buttonStyle(.plain).foregroundStyle(Color(hex: 0xE57C7C))
                                            .help("Excluir esta Ata e o log")
                                        }
                                    }
                                    Text("\(meeting.kindLabel) · \((meeting.finishedAt ?? meeting.createdAt).formatted(date: .abbreviated, time: .shortened))")
                                        .font(.system(size: 11)).foregroundStyle(Theme.muted)
                                    Text((meeting.participantNames ?? []).joined(separator: ", "))
                                        .font(.system(size: 11)).foregroundStyle(Theme.muted).lineLimit(1)
                                }
                                .padding(9)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Theme.panelLight, in: RoundedRectangle(cornerRadius: 9))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(14)
            .frame(width: 360)
            .frame(maxHeight: .infinity)
            .background(Theme.panel.opacity(0.97), in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color(hex: 0xE8C15A).opacity(0.45), lineWidth: 1))
            .shadow(color: .black.opacity(0.45), radius: 18, y: 8)
            .padding(12)
            .transition(.move(edge: .leading).combined(with: .opacity))
        }
    }

    /// Documento da pauta: Ata final, ou Log completo (botão Log).
    /// Em andamento, mostra ao vivo a versão vigente e o log crescendo.
    @ViewBuilder
    private var meetingPanel: some View {
        if let meetingID = store.meetingPanelID,
           let meeting = store.meetings.first(where: { $0.id == meetingID }) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: meeting.isFinished ? "doc.text.fill" : "person.3.fill")
                        .foregroundStyle(Theme.accent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(meeting.isFinished ? "Ata — \(meeting.kindLabel)" : "Pauta — \(meeting.kindLabel)")
                            .font(.system(size: 15, weight: .bold, design: .rounded))
                        Text(meeting.isFinished ? meeting.ataStatusLabel
                             : "● Em processo" + (meeting.currentPhase.map { " · \($0)" } ?? ""))
                            .font(.system(size: 11, weight: meeting.isFinished ? .regular : .bold))
                            .foregroundStyle(meeting.isFinished ? Theme.muted : Color(hex: 0xE5B676))
                    }
                    Spacer()
                    if meeting.status == .running {
                        Button("Encerrar à força") { store.cancelMeeting(meeting.id) }
                            .buttonStyle(ChromeButton())
                            .help("Encerra sem consenso; a Ata registra isso")
                    }
                    if meeting.isFinished {
                        Button { redoMeeting = meeting } label: {
                            Image(systemName: "arrow.counterclockwise")
                        }
                        .buttonStyle(ChromeButton())
                        .help("Refazer pauta")
                        .accessibilityLabel("Refazer pauta")
                    }
                    Button { exportMeetingPDF(meeting) } label: {
                        Image(systemName: "arrow.down.doc")
                    }
                    .buttonStyle(ChromeButton())
                    .help("Exportar PDF")
                    .accessibilityLabel("Exportar PDF")
                    if meeting.isFinished {
                        Button { ataToDelete = meeting } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(ChromeButton())
                        .help("Excluir documento")
                        .accessibilityLabel("Excluir documento")
                    }
                    Button { store.meetingPanelID = nil } label: {
                        Image(systemName: "xmark.circle.fill").font(.system(size: 17)).foregroundStyle(Theme.muted)
                    }
                    .buttonStyle(.plain)
                }
                HStack(spacing: 8) {
                    Button {
                        store.meetingPanelID = nil
                        store.atasPanelVisible = true
                    } label: {
                        Label("Atas", systemImage: "chevron.left")
                    }
                    .buttonStyle(ChromeButton())
                    Spacer()
                    Button { pautaShowingLog = false } label: {
                        Label("Documento", systemImage: "doc.text")
                    }
                    .buttonStyle(ChromeButton(primary: !pautaShowingLog))
                    Button { pautaShowingLog = true } label: {
                        Label("Log", systemImage: "list.bullet.rectangle")
                    }
                    .buttonStyle(ChromeButton(primary: pautaShowingLog))
                }
                Divider().overlay(Theme.line)
                ThinScrollView {
                    if pautaShowingLog {
                        pautaLog(meeting)
                    } else {
                        pautaDocument(meeting)
                    }
                }
                if meeting.status == .running || meeting.status == .waitingPermission {
                    Divider().overlay(Theme.line)
                    VStack(alignment: .leading, spacing: 7) {
                        Text("ADICIONAR INFORMAÇÃO À REUNIÃO")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundStyle(Theme.accent)
                        MultilineTextField(
                            placeholder: "Informação para os agentes considerarem a partir da próxima fala…",
                            text: $userInfoDraft, minLines: 2, maxLines: 4,
                            onSubmit: {
                                store.addUserInfo(meetingID: meeting.id, text: userInfoDraft)
                                userInfoDraft = ""
                            })
                        HStack {
                            Text("Entra no log e no contexto das falas seguintes.")
                                .font(.system(size: 10)).foregroundStyle(Theme.muted)
                            Spacer()
                            Button {
                                store.addUserInfo(meetingID: meeting.id, text: userInfoDraft)
                                userInfoDraft = ""
                            } label: {
                                Label("Adicionar informação", systemImage: "plus.bubble.fill")
                            }
                            .buttonStyle(ChromeButton(primary: true))
                            .disabled(userInfoDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
                } else if meeting.isFinished {
                    Divider().overlay(Theme.line)
                    VStack(alignment: .leading, spacing: 7) {
                        Text("SEU FEEDBACK SOBRE O DOCUMENTO")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundStyle(Theme.accent)
                        MultilineTextField(
                            placeholder: "O que você achou do resultado? Nova perspectiva, correção, ponto que faltou…",
                            text: $feedbackDraft, minLines: 2, maxLines: 4)
                        HStack(spacing: 8) {
                            Stepper(value: $feedbackRounds, in: 1...5) {
                                Text("Rodadas: \(feedbackRounds)")
                                    .font(.system(size: 11, weight: .semibold))
                            }
                            .fixedSize()
                            Spacer()
                            Button {
                                store.saveFeedback(meetingID: meeting.id, text: feedbackDraft)
                                feedbackDraft = ""
                                feedbackNotice = "Feedback salvo na Ata."
                            } label: {
                                Label("Salvar feedback", systemImage: "text.bubble")
                            }
                            .buttonStyle(ChromeButton())
                            .disabled(feedbackDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                        Button {
                            store.startFeedbackRounds(meetingID: meeting.id,
                                                      text: feedbackDraft,
                                                      rounds: feedbackRounds)
                            feedbackDraft = ""
                            feedbackNotice = ""
                            pautaShowingLog = true
                        } label: {
                            Label("Reunir de novo e reavaliar pelo feedback",
                                  systemImage: "person.3.fill")
                        }
                        .buttonStyle(ChromeButton(primary: true))
                        .disabled(feedbackDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .help("Os agentes se reúnem novamente, reavaliam o resultado com a sua nova perspectiva e votam a conclusão de novo")
                        if !feedbackNotice.isEmpty {
                            Text(feedbackNotice).font(.system(size: 11))
                                .foregroundStyle(Theme.accent)
                        }
                    }
                }
            }
            .padding(14)
            .frame(width: 370)
            .frame(maxHeight: .infinity)
            .background(Theme.panel.opacity(0.97), in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.line, lineWidth: 1))
            .shadow(color: .black.opacity(0.45), radius: 18, y: 8)
            .padding(12)
            .transition(.move(edge: .leading).combined(with: .opacity))
        }
    }


    /// Exporta o documento final da pauta como PDF legível (texto limpo).
    private func exportMeetingPDF(_ meeting: MeetingTask) {
        var lines: [String] = []
        lines.append(meeting.isFinished ? "Ata — \(meeting.kindLabel)" : "Pauta — \(meeting.kindLabel)")
        lines.append("Status: \(meeting.ataStatusLabel)")
        lines.append("Data: \((meeting.finishedAt ?? meeting.createdAt).formatted(date: .abbreviated, time: .shortened))")
        lines.append("Participantes: \((meeting.participantNames ?? []).joined(separator: ", "))")
        lines.append("Relator: \(meeting.leaderName ?? "—") · Rodadas: \(meeting.totalRoundsLabel)")
        lines.append("")
        lines.append(meeting.kind == .alinhamentoDiretor ? "Instrução do Diretor" : "Assunto")
        lines.append(cleanReportText(meeting.instruction))
        lines.append("")
        lines.append(meeting.isFinished ? "Conclusão" : "Versão vigente da ideia")
        lines.append(meeting.isFinished
            ? (meeting.result.isEmpty ? "Sem conclusão registrada."
               : splitConclusionMeta(meeting.result).content)
            : splitConclusionMeta(meeting.currentIdea ?? "").content)
        let pdfNotes = meetingContentNotes(meeting)
        if meeting.isFinished && !pdfNotes.isEmpty {
            lines.append("")
            lines.append("Observações sobre o conteúdo")
            lines += pdfNotes.map { "- \(cleanReportText($0))" }
        }
        if let decisions = meeting.decisions, !decisions.isEmpty {
            lines.append("")
            lines.append("Decisões")
            lines += decisions.map { "- \(cleanReportText($0))" }
        }
        if let delegations = meeting.delegations, !delegations.isEmpty {
            lines.append("")
            lines.append("Delegações do CEO")
            lines += delegations.map { "- \(cleanReportText($0))" }
        }
        if let dissents = meeting.dissents, !dissents.isEmpty {
            lines.append("")
            lines.append("Dissensos")
            lines += dissents.map { "- \(cleanReportText($0))" }
        }
        if let infos = meeting.userInfo, !infos.isEmpty {
            lines.append("")
            lines.append("Informações adicionadas pelo usuário na reunião")
            lines += infos.map { "- \(cleanReportText($0))" }
        }
        if let feedbacks = meeting.feedbacks, !feedbacks.isEmpty {
            lines.append("")
            lines.append("Feedback do usuário")
            lines += feedbacks.map { "- \(cleanReportText($0))" }
        }
        let text = lines.joined(separator: "\n")
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        let safeName = meeting.instruction
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }.prefix(6).joined(separator: "-")
        panel.nameFieldStringValue = "Ata-\(safeName.isEmpty ? "pauta" : safeName).pdf"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        var mediaBox = CGRect(x: 0, y: 0, width: 595, height: 842)
        guard let context = CGContext(url as CFURL, mediaBox: &mediaBox, nil) else { return }
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 4
        let attributed = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 12),
            .foregroundColor: NSColor.black,
            .paragraphStyle: paragraph
        ])
        let framesetter = CTFramesetterCreateWithAttributedString(attributed)
        var start = 0
        while start < attributed.length {
            context.beginPDFPage(nil)
            let path = CGPath(rect: CGRect(x: 48, y: 48, width: 499, height: 746), transform: nil)
            let frame = CTFramesetterCreateFrame(
                framesetter, CFRange(location: start, length: 0), path, nil)
            CTFrameDraw(frame, context)
            let visible = CTFrameGetVisibleStringRange(frame)
            context.endPDFPage()
            if visible.length == 0 { break }
            start += visible.length
        }
        context.closePDF()
    }

    /// Observações sobre o conteúdo da conclusão: as salvas mais as que
    /// escaparam para dentro de conclusões antigas, tiradas na exibição.
    private func meetingContentNotes(_ meeting: MeetingTask) -> [String] {
        ((meeting.contentNotes ?? []) + splitConclusionMeta(meeting.result).notes)
            .filter { !$0.isEmpty }
    }

    private func pautaDocument(_ meeting: MeetingTask) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            if !meeting.isFinished {
                VStack(alignment: .leading, spacing: 3) {
                    Text("● EM PROCESSO\(meeting.currentPhase.map { " · \($0)" } ?? "")")
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundStyle(Color(hex: 0xE5B676))
                    if let speaker = meeting.speakerName {
                        Text("Com a palavra: \(speaker)")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(Theme.text)
                    } else {
                        Text("Com a palavra: aguardando o próximo agente…")
                            .font(.system(size: 12)).foregroundStyle(Theme.muted)
                    }
                    Text("Documento em processo: a reunião ainda não foi finalizada.")
                        .font(.system(size: 11)).foregroundStyle(Theme.muted)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(hex: 0x3A2E1E), in: RoundedRectangle(cornerRadius: 9))
            }
            detail(meeting.kind == .alinhamentoDiretor ? "Instrução do Diretor" : "Assunto", meeting.instruction)
            if meeting.isFinished {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text("CONCLUSÃO")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundStyle(Theme.accent)
                        Spacer(minLength: 0)
                        if !meeting.result.isEmpty {
                            Button {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(splitConclusionMeta(meeting.result).content, forType: .string)
                                copiedConclusionID = meeting.id
                            } label: {
                                Image(systemName: copiedConclusionID == meeting.id ? "checkmark" : "doc.on.doc")
                                    .font(.system(size: 11, weight: .semibold))
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(Theme.accent)
                            .help(copiedConclusionID == meeting.id ? "Conclusão copiada" : "Copiar conclusão")
                            .accessibilityLabel("Copiar conclusão")
                        }
                    }
                    Text(meeting.result.isEmpty ? "Sem conclusão registrada." : splitConclusionMeta(meeting.result).content)
                        .font(.system(size: 12))
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(hex: 0x1E3A34), in: RoundedRectangle(cornerRadius: 9))
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    Text("VERSÃO VIGENTE DA IDEIA · v\(meeting.ideaVersion ?? 0)")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundStyle(Theme.accent)
                    Text((meeting.currentIdea ?? "").isEmpty
                         ? "A ideia ainda está vazia — o primeiro agente vai abri-la."
                         : splitConclusionMeta(meeting.currentIdea ?? "").content)
                        .font(.system(size: 12))
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                    Text("Os agentes só saem da sala após a conclusão votada (Ata). Quem cair vai para a Enfermaria e, se tiver alta antes do fim, volta para a sala.")
                        .font(.system(size: 11)).foregroundStyle(Theme.muted)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.panelLight, in: RoundedRectangle(cornerRadius: 9))
            }
            // Dados/explicações sobre o conteúdo: abaixo da conclusão,
            // em seção própria — nunca dentro dela.
            if meeting.isFinished && !meetingContentNotes(meeting).isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("OBSERVAÇÕES SOBRE O CONTEÚDO").font(.system(size: 10, weight: .bold, design: .monospaced)).foregroundStyle(Theme.muted)
                    ForEach(Array(meetingContentNotes(meeting).enumerated()), id: \.offset) { _, note in
                        Text("• \(cleanReportText(note))").font(.system(size: 12))
                            .foregroundStyle(Theme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            if let decisions = meeting.decisions, !decisions.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("DECISÕES").font(.system(size: 10, weight: .bold, design: .monospaced)).foregroundStyle(Theme.muted)
                    ForEach(decisions, id: \.self) { decision in
                        Text("• \(cleanReportText(decision))").font(.system(size: 12))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            if let delegations = meeting.delegations, !delegations.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("DELEGAÇÕES DO CEO").font(.system(size: 10, weight: .bold, design: .monospaced)).foregroundStyle(Theme.accent)
                    ForEach(delegations, id: \.self) { delegation in
                        Text("• \(cleanReportText(delegation))").font(.system(size: 12))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(hex: 0x1E3A34), in: RoundedRectangle(cornerRadius: 9))
            }
            if let dissents = meeting.dissents, !dissents.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("DISSENSOS").font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundStyle(Color(hex: 0xE5B676))
                    ForEach(dissents, id: \.self) { dissent in
                        Text("• \(cleanReportText(dissent))").font(.system(size: 12))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            if let infos = meeting.userInfo, !infos.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("INFORMAÇÕES ADICIONADAS POR VOCÊ NA REUNIÃO")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundStyle(Theme.accent)
                    ForEach(infos, id: \.self) { info in
                        Text("• \(cleanReportText(info))").font(.system(size: 12))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            if let feedbacks = meeting.feedbacks, !feedbacks.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("SEU FEEDBACK")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundStyle(Theme.accent)
                    ForEach(feedbacks, id: \.self) { feedback in
                        Text("• \(cleanReportText(feedback))").font(.system(size: 12))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let total = meeting.feedbackRoundsTotal, total > 0 {
                        Text("Reavaliação pelo feedback: \(total) rodada(s) no total.")
                            .font(.system(size: 11)).foregroundStyle(Theme.muted)
                    }
                }
            }
            detail("Participantes", (meeting.participantNames ?? []).joined(separator: ", "))
            detail("Relator", meeting.leaderName ?? "—")
            detail("Rodadas", meeting.totalRoundsLabel)
            detail("Data", (meeting.finishedAt ?? meeting.createdAt)
                .formatted(date: .abbreviated, time: .shortened))
            detail("Status", meeting.ataStatusLabel)
        }
    }

    private func pautaLog(_ meeting: MeetingTask) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if !meeting.isFinished {
                VStack(alignment: .leading, spacing: 4) {
                    Text("VERSÃO VIGENTE · v\(meeting.ideaVersion ?? 0)\(meeting.speakerName.map { " · com a palavra: \($0)" } ?? "")")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundStyle(Theme.accent)
                    Text((meeting.currentIdea ?? "").isEmpty ? "(ideia ainda vazia)" : cleanReportText(meeting.currentIdea ?? ""))
                        .font(.system(size: 12))
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                .padding(9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(hex: 0x1E3A34), in: RoundedRectangle(cornerRadius: 9))
            }
            if meeting.messages.isEmpty {
                Text(meeting.status == .running
                     ? "Os agentes estão indo para a sala de reuniões…"
                     : "Sem falas registradas.")
                    .font(.system(size: 12)).foregroundStyle(Theme.muted)
            }
            ForEach(meeting.messages) { message in
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(message.agentName) · \(message.phase ?? "Rodada \(message.round)")\(message.position.map { " · \($0.rawValue)" } ?? "")")
                        .font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.accent)
                    Text(cleanReportText(message.text))
                        .font(.system(size: 12))
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                .padding(9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.panelLight, in: RoundedRectangle(cornerRadius: 9))
            }
        }
    }


    @ViewBuilder
    private var fiscalPanel: some View {
        if store.fiscalPanelVisible {
            let round = store.fiscalRounds.first { $0.id == selectedFiscalRoundID }
                ?? store.fiscalRounds.first
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.shield.fill").foregroundStyle(Color(hex: 0xE8C15A))
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text("Sala do Fiscal").font(.system(size: 15, weight: .bold, design: .rounded))
                            Text("SISTEMA").font(.system(size: 9, weight: .bold, design: .monospaced))
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(Color(hex: 0xE8C15A).opacity(0.25), in: Capsule())
                                .foregroundStyle(Color(hex: 0xE8C15A))
                        }
                        Text(store.fiscalRunning ? "Em ronda…" : store.fiscalConfig.scheduleLabel)
                            .font(.system(size: 11)).foregroundStyle(Theme.muted)
                    }
                    Spacer()
                    Button { store.fiscalPanelVisible = false } label: {
                        Image(systemName: "xmark.circle.fill").font(.system(size: 17)).foregroundStyle(Theme.muted)
                    }
                    .buttonStyle(.plain)
                }
                detail("Fiscal", "Rotina do sistema, sem IA — testa modelos e cota")
                if let last = store.fiscalConfig.lastRoundAt {
                    detail("Última ronda", last.formatted(date: .abbreviated, time: .shortened))
                }
                if !store.fiscalNotice.isEmpty {
                    Text(store.fiscalNotice)
                        .font(.system(size: 12)).foregroundStyle(Color(hex: 0xE5B676))
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 8) {
                    Button {
                        selectedFiscalRoundID = nil
                        store.fiscalizeNow()
                    } label: {
                        Label(store.fiscalRunning ? "Fiscalizando…" : "Fiscalizar agora",
                              systemImage: "magnifyingglass")
                    }
                    .buttonStyle(ChromeButton(primary: true))
                    .disabled(store.fiscalRunning)
                    Button { showingFiscalEditor = true } label: {
                        Label("Configurar", systemImage: "gearshape.fill")
                    }
                    .buttonStyle(ChromeButton())
                }
                Divider().overlay(Theme.line)
                ThinScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        if let round {
                            HStack(spacing: 6) {
                                Text(round.date.formatted(date: .abbreviated, time: .shortened))
                                    .font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.accent)
                                Spacer(minLength: 0)
                                Text(round.usedLLM ? "Parecer do LLM" : "Relatório factual")
                                    .font(.system(size: 10, design: .monospaced)).foregroundStyle(Theme.muted)
                            }
                            Text(round.summary)
                                .font(.system(size: 12, weight: .semibold))
                                .fixedSize(horizontal: false, vertical: true)
                            ForEach(round.agentReports) { report in
                                HStack(spacing: 7) {
                                    Circle().fill(verdictColor(report.verdict)).frame(width: 8, height: 8)
                                    Text(report.agentName).font(.system(size: 12, weight: .semibold))
                                    Spacer(minLength: 0)
                                    Text(report.verdict.rawValue)
                                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                                        .padding(.horizontal, 7).padding(.vertical, 3)
                                        .background(verdictColor(report.verdict).opacity(0.22), in: Capsule())
                                }
                                .padding(8)
                                .background(Theme.panelLight, in: RoundedRectangle(cornerRadius: 8))
                            }
                            Text(cleanReportText(round.report))
                                .font(.system(size: 12))
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)
                        } else {
                            Text("Nenhuma ronda ainda. Toque em Fiscalizar agora ou defina a frequência na configuração. O Fiscal é rotina do sistema: testa os modelos e a cota sem usar IA.")
                                .font(.system(size: 12)).foregroundStyle(Theme.muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if store.fiscalRounds.count > 1 {
                            Divider().overlay(Theme.line)
                            Text("RONDAS ANTERIORES")
                                .font(.system(size: 10, weight: .bold, design: .monospaced))
                                .foregroundStyle(Theme.muted)
                            ForEach(store.fiscalRounds) { past in
                                Button {
                                    selectedFiscalRoundID = past.id
                                } label: {
                                    HStack {
                                        Text(past.date.formatted(date: .abbreviated, time: .shortened))
                                            .font(.system(size: 12))
                                        Spacer()
                                        Text(past.summary).font(.system(size: 11))
                                            .foregroundStyle(Theme.muted).lineLimit(1)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .padding(14)
            .frame(width: 360)
            .frame(maxHeight: .infinity)
            .background(Theme.panel.opacity(0.97), in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color(hex: 0xE8C15A).opacity(0.45), lineWidth: 1))
            .shadow(color: .black.opacity(0.45), radius: 18, y: 8)
            .padding(12)
            .transition(.move(edge: .leading).combined(with: .opacity))
        }
    }



    // MARK: - Tela da Empresa (dashboard de setores)

    /// Um setor no dashboard: sala de lotação ou sala obrigatória
    /// do sistema, com quem trabalha ali agora.
    private struct CompanySector: Identifiable {
        var id: String
        var name: String
        var icon: String
        var note: String
        var actors: [ActorState]
        /// Linha extra de agente do sistema (Fiscal/TI) ou do Diretor.
        var systemLine: (name: String, detail: String, active: Bool)? = nil
    }

    private var companySectors: [CompanySector] {
        let actors = store.actors
        func home(_ actor: ActorState) -> Bool { !actor.agent.isCEO }
        var sectors: [CompanySector] = [
            CompanySector(id: "principal", name: "Escritório principal",
                          icon: "sofa.fill",
                          note: "Convivência: café, descanso e mesinhas",
                          actors: actors.filter { home($0) && $0.agent.room == .principal && $0.agent.roomID == nil })
        ]
        for room in store.companyRooms {
            sectors.append(CompanySector(
                id: "room:\(room.id.uuidString)", name: room.name,
                icon: "square.grid.2x2", note: "Setor \(room.kind.rawValue)",
                actors: actors.filter { home($0) && $0.agent.roomID == room.id }))
        }
        sectors.append(CompanySector(
            id: "ceo", name: "Sala do CEO", icon: "crown.fill",
            note: store.ceoAgent.map { "\($0.name) responde pela empresa" }
                ?? "Nenhum CEO escolhido",
            actors: actors.filter { $0.agent.isCEO || $0.agent.room == .ceo }))
        sectors.append(CompanySector(
            id: "ti", name: "TI", icon: "server.rack",
            note: "Agente do sistema: APIs e Skills",
            actors: actors.filter { home($0) && $0.agent.room == .ti },
            systemLine: ("TI · Sistema",
                         store.tiRunning ? "Verificando agora…" : store.tiScheduleLabel,
                         // Vida de NPC/modelo configurado não é trabalho:
                         // ativo só em verificação real.
                         store.tiRunning)))
        sectors.append(CompanySector(
            id: "fiscal", name: "Sala do Fiscal", icon: "checkmark.shield.fill",
            note: "Agente do sistema: ronda e fiscalização",
            actors: [],
            systemLine: ("Fiscal · Sistema",
                         store.fiscalRunning ? "Em ronda agora…" : store.fiscalConfig.scheduleLabel,
                         // Vida de NPC/modelo configurado não é trabalho:
                         // ativo só em ronda real.
                         store.fiscalRunning)))
        // Só pauta real em andamento: conversa de NPC/standby
        // não coloca ninguém na sala de reuniões do dashboard.
        let inMeeting = actors.filter { actor in
            store.meetings.contains {
                !$0.isFinished && $0.status == .running
                    && $0.participantIDs.contains(actor.id)
            }
        }
        let activeMeetings = store.meetings.filter { !$0.isFinished }.count
        sectors.append(CompanySector(
            id: "reunioes", name: "Sala de reuniões", icon: "person.3.fill",
            note: activeMeetings == 0 ? "Nenhuma pauta em processo"
                : "\(activeMeetings) pauta(s) em processo",
            actors: inMeeting))
        sectors.append(CompanySector(
            id: "enfermaria", name: "Enfermaria", icon: "cross.case.fill",
            note: store.infirmaryRecords.isEmpty
                ? "Ninguém internado" : "Modelo fora do ar, reconectando",
            actors: actors.filter { actor in
                store.infirmaryRecords.contains { $0.agentID == actor.id }
            }))
        sectors.append(CompanySector(
            id: "diretor", name: "Sala do Diretor", icon: "laptopcomputer",
            note: "Notebook e Drive dos agentes",
            actors: [],
            systemLine: ("Diretor", store.companyName, true)))
        return sectors
    }

    /// Status ao vivo do agente no dashboard, com a cor do selo.
    private func dashboardStatus(_ actor: ActorState) -> (label: String, color: Color) {
        if store.infirmaryRecords.contains(where: { $0.agentID == actor.id }) {
            return ("Enfermaria", Color(hex: 0xE57C7C))
        }
        if store.isQuotaResting(actor.id) {
            return ("Descansando · cota esgotada", Color(hex: 0xE8C97A))
        }
        if !actor.agent.isConfigured {
            return ("Sem modelo", Theme.muted)
        }
        if actor.executingTask
            || actor.agent.tasks.contains(where: { $0.status == .running }) {
            return ("Trabalhando", Theme.accent)
        }
        if store.meetings.contains(where: {
            !$0.isFinished && $0.status == .running
                && $0.participantIDs.contains(actor.id)
        }) {
            return ("Em pauta", Color(hex: 0x72A9F5))
        }
        // Atividade de NPC (no computador, conversando com colega,
        // café, caminhada) não é trabalho: é standby. "Trabalhando"
        // só com tarefa real executando, e "Em pauta" só em pauta
        // real em andamento, acima.
        switch actor.activity {
        case .working, .talking: return ("Standby", Theme.muted)
        case .waitingPermission: return ("Aguardando permissão", Color(hex: 0xE5B676))
        case .resting: return ("Descansando", Color(hex: 0xE8C97A))
        case .infirmary: return ("Enfermaria", Color(hex: 0xE57C7C))
        case .coffee: return ("Standby · no café", Theme.muted)
        case .walking: return ("Standby · caminhando", Theme.muted)
        case .waiting: return ("Standby · aguardando", Theme.muted)
        case .idle, .available: return ("Standby", Theme.muted)
        }
    }

    private func sectorState(_ sector: CompanySector)
        -> (label: String, color: Color, running: Int, pending: Int, failed: Int) {
        let tasks = sector.actors.flatMap { $0.agent.tasks }
        let running = tasks.filter { $0.status == .running }.count
        let pending = tasks.filter { $0.status == .pending }.count
        let failed = tasks.filter { $0.status == .failed }.count
        let working = sector.actors.contains {
            dashboardStatus($0).label == "Trabalhando"
                || dashboardStatus($0).label == "Em pauta"
        }
        if sector.id == "enfermaria" {
            return sector.actors.isEmpty
                ? ("Livre", Theme.accent, running, pending, failed)
                : ("Atenção", Color(hex: 0xE57C7C), running, pending, failed)
        }
        if working || running > 0 || (sector.systemLine?.active == true
                                      && sector.actors.isEmpty) {
            return ("Ativo", Theme.accent, running, pending, failed)
        }
        if !sector.actors.isEmpty,
           sector.actors.allSatisfy({ dashboardStatus($0).label == "Sem modelo"
               || dashboardStatus($0).label.hasPrefix("Descansando · cota")
               || dashboardStatus($0).label == "Enfermaria" }) {
            return ("Parado", Color(hex: 0xE5B676), running, pending, failed)
        }
        return (sector.actors.isEmpty && sector.systemLine == nil
                    ? "Parado" : "Standby",
                Theme.muted, running, pending, failed)
    }

    /// Dashboard da empresa: setores com quem trabalha em cada um,
    /// modelo, função e status ao vivo, para Diretor e CEO verem
    /// quem é quem e qual setor está ativo ou parado.
    @ViewBuilder
    private var companyDashboardPanel: some View {
        if showingCompanyDashboard {
            let sectors = companySectors
            let allTasks = store.actors.flatMap { $0.agent.tasks }
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "building.2.fill").foregroundStyle(Theme.gold)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Empresa").font(.system(size: 15, weight: .bold, design: .rounded))
                        Text("\(store.companyName) · \(store.actors.count) agente(s) · \(sectors.count) setores")
                            .font(.system(size: 11)).foregroundStyle(Theme.muted).lineLimit(1)
                    }
                    Spacer()
                    companyRoomsButton
                    Button { showingCompanyDashboard = false } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 17)).foregroundStyle(Theme.muted)
                    }
                    .buttonStyle(.plain)
                }
                HStack(spacing: 6) {
                    ceoCount("Trabalhando", store.actors.filter {
                        dashboardStatus($0).label == "Trabalhando"
                    }.count)
                    ceoCount("Pendentes", allTasks.filter { $0.status == .pending }.count)
                    ceoCount("Com erro", allTasks.filter { $0.status == .failed }.count)
                    ceoCount("Enfermaria", store.infirmaryRecords.count)
                    ceoCount("Cota", store.quotaRestRecords.count)
                }
                ThinScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 10)],
                              alignment: .leading, spacing: 10) {
                        ForEach(sectors) { sector in
                            companySectorCard(sector)
                        }
                    }
                    .padding(.bottom, 2)
                }
            }
            .padding(14)
            .frame(maxWidth: 980, maxHeight: .infinity)
            .background(Theme.panel.opacity(0.97), in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14)
                .stroke(Theme.gold.opacity(0.55), lineWidth: 1.5))
            .shadow(color: .black.opacity(0.45), radius: 18, y: 8)
            .padding(12)
            .transition(.move(edge: .leading).combined(with: .opacity))
        }
    }

    private func companySectorCard(_ sector: CompanySector) -> some View {
        let state = sectorState(sector)
        let highlighted = highlightedSectorID == sector.id
        return VStack(alignment: .leading, spacing: 8) {
            Button {
                // Destaca o setor: cartão marcado e o primeiro agente
                // dele selecionado na cena, com o balão do nome.
                highlightedSectorID = highlighted ? nil : sector.id
                if !highlighted, let first = sector.actors.first {
                    store.selectedID = first.id
                    store.sidebarHoveredID = first.id
                } else if store.sidebarHoveredID != nil {
                    store.sidebarHoveredID = nil
                }
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: sector.icon).foregroundStyle(state.color)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(sector.name)
                            .font(.system(size: 13, weight: .bold, design: .rounded))
                            .foregroundStyle(Theme.text).lineLimit(1)
                        Text(sector.note)
                            .font(.system(size: 10)).foregroundStyle(Theme.muted).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Text(state.label.uppercased())
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(state.color.opacity(0.22), in: Capsule())
                        .foregroundStyle(state.color)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Destacar \(sector.name) na cena")
            HStack(spacing: 10) {
                Text("▶ \(state.running) em andamento")
                Text("◷ \(state.pending) pendente(s)")
                Text("✕ \(state.failed) com erro")
                    .foregroundStyle(state.failed > 0
                        ? Color(hex: 0xE57C7C) : Theme.muted)
            }
            .font(.system(size: 10, design: .monospaced))
            .foregroundStyle(Theme.muted)
            if sector.actors.isEmpty && sector.systemLine == nil {
                Text("Ninguém neste setor.")
                    .font(.system(size: 11)).foregroundStyle(Theme.muted)
            }
            ForEach(sector.actors) { actor in
                companyAgentRow(actor)
            }
            if let system = sector.systemLine {
                HStack(spacing: 8) {
                    Image(systemName: sector.icon)
                        .font(.system(size: 13))
                        .frame(width: 36, height: 36)
                        .background(Theme.panelLight, in: RoundedRectangle(cornerRadius: 8))
                        .foregroundStyle(state.color)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(system.name)
                            .font(.system(size: 12, weight: .semibold)).lineLimit(1)
                        Text(system.detail)
                            .font(.system(size: 10)).foregroundStyle(Theme.muted).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Circle().fill(system.active ? Theme.accent : Theme.muted)
                        .frame(width: 8, height: 8)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.panelLight.opacity(0.55),
                    in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10)
            .stroke(highlighted ? Theme.gold : Theme.line,
                    lineWidth: highlighted ? 2 : 1))
    }

    private func companyAgentRow(_ actor: ActorState) -> some View {
        let agent = actor.agent
        let color = Color(hex: agent.identityColor.hex)
        let status = dashboardStatus(actor)
        let function = agent.declaredFunction
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return Button {
            showingCompanyDashboard = false
            store.detailsReturnToTasks = false
            store.detailsTaskFocus = false
            store.selectedID = actor.id
            store.detailsVisible = true
        } label: {
            HStack(spacing: 8) {
                AgentAvatar(appearance: agent.appearance,
                            identityColor: agent.identityColor.hex)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(agent.name)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Theme.text).lineLimit(1)
                        if agent.isCEO {
                            Text("CEO")
                                .font(.system(size: 8, weight: .bold, design: .monospaced))
                                .padding(.horizontal, 5).padding(.vertical, 1)
                                .background(color.opacity(0.3), in: Capsule())
                                .foregroundStyle(color)
                        }
                        Text(function.isEmpty ? agent.role.rawValue : function)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(color).lineLimit(1)
                    }
                    Text(agent.modelLabel)
                        .font(.system(size: 10)).foregroundStyle(Theme.muted).lineLimit(1)
                    HStack(spacing: 4) {
                        Circle().fill(status.color).frame(width: 7, height: 7)
                        Text(status.label)
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundStyle(status.color).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                Circle().fill(color).frame(width: 9, height: 9)
                    .overlay(Circle().stroke(Color.white.opacity(0.35), lineWidth: 1))
            }
            .padding(7)
            .background(color.opacity(0.13), in: RoundedRectangle(cornerRadius: 9))
            .overlay(alignment: .leading) {
                RoundedRectangle(cornerRadius: 2).fill(color)
                    .frame(width: 4).padding(.vertical, 5)
            }
            .overlay(RoundedRectangle(cornerRadius: 9)
                .stroke(color.opacity(0.5), lineWidth: 1))
            .saturation(store.isAgentOffline(actor.id) ? 0 : 1)
            .opacity(store.isAgentOffline(actor.id) ? 0.55 : 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Abrir \(agent.name)")
        .onHover { inside in
            if inside {
                store.sidebarHoveredID = actor.id
            } else if store.sidebarHoveredID == actor.id
                        && highlightedSectorID == nil {
                store.sidebarHoveredID = nil
            }
        }
    }

    /// Painel do CEO: quadro da empresa, verificação (só visita
    /// setor com processo travado), missão para delegar e histórico.
    @ViewBuilder
    private var ceoPanel: some View {
        if store.ceoPanelVisible {
            let ceo = store.ceoAgent
            let report = store.ceoReports.first { $0.id == selectedCEOReportID }
                ?? store.ceoReports.first
            let allTasks = store.actors.flatMap { $0.agent.tasks }
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "crown.fill")
                        .foregroundStyle(ceo.map { Color(hex: $0.identityColor.hex) } ?? Theme.gold)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text("Sala do CEO").font(.system(size: 15, weight: .bold, design: .rounded))
                            if let ceo {
                                Text("CEO").font(.system(size: 9, weight: .bold, design: .monospaced))
                                    .padding(.horizontal, 6).padding(.vertical, 2)
                                    .background(Color(hex: ceo.identityColor.hex).opacity(0.3), in: Capsule())
                                    .foregroundStyle(Color(hex: ceo.identityColor.hex))
                            }
                        }
                        Text(ceo.map { "\($0.name) · \(store.ceoRunning ? "verificando…" : store.ceoConfig.scheduleLabel)" }
                             ?? "Nenhum CEO escolhido")
                            .font(.system(size: 11)).foregroundStyle(Theme.muted)
                    }
                    Spacer()
                    Button { store.ceoPanelVisible = false } label: {
                        Image(systemName: "xmark.circle.fill").font(.system(size: 17)).foregroundStyle(Theme.muted)
                    }
                    .buttonStyle(.plain)
                }
                if let ceo {
                    detail("Modelo do CEO", ceo.modelLabel)
                    // Quadro de números é informação complementar: fica
                    // atrás deste botão, na frente da tela, para a Sala
                    // do CEO ficar enxuta.
                    Button { ceoDashboardVisible.toggle() } label: {
                        Label(ceoDashboardVisible ? "Ocultar quadro da empresa" : "Quadro da empresa",
                              systemImage: "chart.bar.fill")
                    }
                    .buttonStyle(ChromeButton())
                    .help("Números da empresa: tarefas, pautas, enfermaria e agentes")
                    if ceoDashboardVisible {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) {
                                Text("QUADRO DA EMPRESA")
                                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                                    .foregroundStyle(Theme.muted)
                                Spacer(minLength: 0)
                                Button { ceoDashboardVisible = false } label: {
                                    Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.muted)
                                }.buttonStyle(.plain)
                            }
                            HStack(spacing: 6) {
                                ceoCount("Em andamento", allTasks.filter { $0.status == .running }.count)
                                ceoCount("Pendentes", allTasks.filter { $0.status == .pending }.count)
                                ceoCount("Concluídas", allTasks.filter { $0.status == .done }.count)
                                ceoCount("Com erro", allTasks.filter { $0.status == .failed }.count)
                            }
                            HStack(spacing: 6) {
                                ceoCount("Pautas", store.meetings.filter { !$0.isFinished }.count)
                                ceoCount("Enfermaria", store.infirmaryRecords.count)
                                ceoCount("Agentes", store.actors.count)
                            }
                        }
                        .padding(10)
                        .background(Theme.panelLight, in: RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.line, lineWidth: 1))
                    }
                    if !store.ceoNotice.isEmpty {
                        Text(store.ceoNotice)
                            .font(.system(size: 12)).foregroundStyle(Color(hex: 0xE5B676))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    HStack(spacing: 8) {
                        Button {
                            selectedCEOReportID = nil
                            store.ceoCheckNow()
                        } label: {
                            Label(store.ceoRunning ? "Verificando…" : "Verificar agora",
                                  systemImage: "magnifyingglass")
                        }
                        .buttonStyle(ChromeButton(primary: true))
                        .disabled(store.ceoRunning)
                        Picker("Automática", selection: Binding(
                            get: { store.ceoConfig.intervalMinutes },
                            set: { value in
                                var config = store.ceoConfig
                                config.intervalMinutes = value
                                config.isEnabled = value > 0
                                store.updateCEOConfig(config)
                            })) {
                            Text("Manual").tag(0)
                            Text("15 min").tag(15)
                            Text("30 min").tag(30)
                            Text("60 min").tag(60)
                            Text("2 h").tag(120)
                        }
                        .pickerStyle(.menu).labelsHidden().frame(width: 105)
                        .help("Verificação automática do CEO")
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("MISSÃO PARA O CEO DELEGAR")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundStyle(Theme.muted)
                        MultilineTextField(placeholder: "Ex.: lançar a campanha de Natal…",
                                           text: $ceoMissionDraft, minLines: 2, maxLines: 4)
                        Button {
                            store.ceoGiveMission(ceoMissionDraft)
                            ceoMissionDraft = ""
                        } label: {
                            Label("Dar missão ao CEO", systemImage: "paperplane.fill")
                        }
                        .buttonStyle(ChromeButton())
                        .disabled(store.ceoRunning
                                  || ceoMissionDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("FECHAMENTO DO DIA")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundStyle(Theme.muted)
                        HStack(spacing: 6) {
                            Text("Todo dia às").font(.system(size: 12))
                            Picker("Hora", selection: Binding(
                                get: { store.dailyClosingHour },
                                set: { store.updateDailyClosingTime(
                                    hour: $0, minute: store.dailyClosingMinute) })) {
                                ForEach(0..<24, id: \.self) { hour in
                                    Text(String(format: "%02d", hour)).tag(hour)
                                }
                            }
                            .pickerStyle(.menu).labelsHidden().frame(width: 58)
                            Text(":").font(.system(size: 12))
                            Picker("Minuto", selection: Binding(
                                get: { store.dailyClosingMinute },
                                set: { store.updateDailyClosingTime(
                                    hour: store.dailyClosingHour, minute: $0) })) {
                                ForEach([0, 15, 30, 45], id: \.self) { minute in
                                    Text(String(format: "%02d", minute)).tag(minute)
                                }
                            }
                            .pickerStyle(.menu).labelsHidden().frame(width: 58)
                            Spacer(minLength: 0)
                            Button {
                                selectedCEOReportID = nil
                                store.generateDailyClosingNow()
                            } label: {
                                Label("Gerar agora", systemImage: "sunset")
                            }
                            .buttonStyle(ChromeButton())
                            .help("Gera o fechamento de hoje agora, sem esperar o horário")
                        }
                        Text("Relatório factual do dia (sem IA): feito, decisões, em andamento, previstas para tal hora e pendências. O que concluir depois aparece no fechamento do dia seguinte. Fica aqui no histórico e no Drive, se definido.")
                            .font(.system(size: 11)).foregroundStyle(Theme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                        if let closing = store.ceoReports.first(where: {
                            $0.summary.hasPrefix("Fechamento de")
                        }) {
                            Button { selectedCEOReportID = closing.id } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "doc.text")
                                    Text(closing.summary).lineLimit(2)
                                    Spacer(minLength: 0)
                                }
                                .font(.system(size: 11, weight: .semibold))
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(Theme.accent)
                            .help("Abrir o último fechamento do dia")
                        }
                    }
                } else {
                    Text("Escolha o CEO: abra as configurações de um agente (engrenagem na barra lateral) e ligue “É o CEO da empresa”. Só um por empresa; ele senta na Sala do CEO, acompanha o quadro do notebook dele, resolve processo travado e delega suas missões.")
                        .font(.system(size: 12)).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Divider().overlay(Theme.line)
                ThinScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        if let report {
                            HStack(spacing: 6) {
                                Text(report.date.formatted(date: .abbreviated, time: .shortened))
                                    .font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.accent)
                                Spacer(minLength: 0)
                                Text(report.usedLLM ? "Relatório do CEO" : "Relatório factual")
                                    .font(.system(size: 10, design: .monospaced)).foregroundStyle(Theme.muted)
                            }
                            Text(report.summary)
                                .font(.system(size: 12, weight: .semibold))
                                .fixedSize(horizontal: false, vertical: true)
                            if !report.visitedSectors.isEmpty {
                                Text("Setores visitados pessoalmente: \(report.visitedSectors.joined(separator: ", "))")
                                    .font(.system(size: 11)).foregroundStyle(Theme.muted)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Text(cleanReportText(report.report))
                                .font(.system(size: 12))
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)
                            if let path = report.drivePath {
                                Text("Salvo no Drive: \(path)")
                                    .font(.system(size: 10)).foregroundStyle(Theme.muted)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        } else if ceo != nil {
                            Text("Nenhuma verificação ainda. Toque em Verificar agora: ele vê o quadro do notebook e só levanta para setor com processo travado.")
                                .font(.system(size: 12)).foregroundStyle(Theme.muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if store.ceoReports.count > 1 {
                            Divider().overlay(Theme.line)
                            Text("VERIFICAÇÕES ANTERIORES")
                                .font(.system(size: 10, weight: .bold, design: .monospaced))
                                .foregroundStyle(Theme.muted)
                            ForEach(store.ceoReports) { past in
                                Button { selectedCEOReportID = past.id } label: {
                                    HStack {
                                        Text(past.date.formatted(date: .abbreviated, time: .shortened))
                                            .font(.system(size: 12))
                                        Spacer()
                                        Text(past.summary).font(.system(size: 11))
                                            .foregroundStyle(Theme.muted).lineLimit(1)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        if !store.ceoMissions.isEmpty {
                            Divider().overlay(Theme.line)
                            Text("MISSÕES DELEGADAS")
                                .font(.system(size: 10, weight: .bold, design: .monospaced))
                                .foregroundStyle(Theme.muted)
                            ForEach(store.ceoMissions) { mission in
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(alignment: .top, spacing: 8) {
                                        Text(mission.mission).font(.system(size: 12, weight: .semibold))
                                            .fixedSize(horizontal: false, vertical: true)
                                        Spacer(minLength: 0)
                                        Button {
                                            store.ceoGiveMission(mission.mission)
                                        } label: { Image(systemName: "arrow.clockwise") }
                                        .buttonStyle(.plain)
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(Theme.accent)
                                        .disabled(store.ceoRunning)
                                        .help("Refazer missão")
                                        .accessibilityLabel("Refazer missão")
                                        Button {
                                            NSPasteboard.general.clearContents()
                                            NSPasteboard.general.setString(mission.mission, forType: .string)
                                            copiedCEOMissionID = mission.id
                                        } label: {
                                            Image(systemName: copiedCEOMissionID == mission.id ? "checkmark" : "doc.on.doc")
                                        }
                                        .buttonStyle(.plain)
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(Theme.accent)
                                        .help(copiedCEOMissionID == mission.id ? "Missão copiada" : "Copiar missão")
                                        .accessibilityLabel("Copiar missão")
                                    }
                                    ForEach(mission.assignments, id: \.self) { assignment in
                                        Text("- \(assignment)").font(.system(size: 11))
                                            .foregroundStyle(Theme.muted)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                    Text(mission.summary).font(.system(size: 10, design: .monospaced))
                                        .foregroundStyle(Theme.muted)
                                }
                                .padding(8)
                                .background(Theme.panelLight, in: RoundedRectangle(cornerRadius: 8))
                            }
                        }
                    }
                }
            }
            .padding(14)
            .frame(width: 380)
            .frame(maxHeight: .infinity)
            .background(Theme.panel.opacity(0.97), in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14)
                .stroke((ceo.map { Color(hex: $0.identityColor.hex) } ?? Theme.gold).opacity(0.55), lineWidth: 1.5))
            .shadow(color: .black.opacity(0.45), radius: 18, y: 8)
            .padding(12)
            .transition(.move(edge: .leading).combined(with: .opacity))
        }
    }

    private func ceoCount(_ label: String, _ value: Int) -> some View {
        VStack(spacing: 1) {
            Text("\(value)").font(.system(size: 14, weight: .bold, design: .rounded))
            Text(label).font(.system(size: 9)).foregroundStyle(Theme.muted).lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .background(Theme.panelLight, in: RoundedRectangle(cornerRadius: 8))
    }

    private var ceoPermissionCard: some View {
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 14) {
                Label("CEO verificar e resolver?", systemImage: "crown.fill")
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                Text("O CEO \(store.ceoAgent?.name ?? "") vai ver o quadro da empresa do notebook dele (\(store.ceoAgent?.modelLabel ?? "")), ir pessoalmente só ao setor com processo travado e resolver: delegar para agente capaz ou repetir com instruções. Missão do Diretor ele delega em tarefas. O que depender de você fica registrado como bloqueio exato no relatório.")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    Button("Negar") { store.resolveCEOPermission(allow: false, always: false) }
                        .buttonStyle(ChromeButton())
                    Spacer()
                    Button("Permitir para sempre") { store.resolveCEOPermission(allow: true, always: true) }
                        .buttonStyle(ChromeButton())
                    Button("Permitir") { store.resolveCEOPermission(allow: true, always: false) }
                        .buttonStyle(ChromeButton(primary: true))
                        .keyboardShortcut(.defaultAction)
                }
            }
            .padding(22)
            .frame(width: 460)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(Theme.line, lineWidth: 1))
            .shadow(color: .black.opacity(0.4), radius: 24, y: 10)
        }
    }

    /// Cor de identidade do agente pelo nome, para a Enfermaria
    /// mostrar o paciente na cor dele.
    private func agentIdentityColor(name: String) -> Color {
        if let actor = store.actors.first(where: { $0.agent.name == name }) {
            return Color(hex: actor.agent.identityColor.hex)
        }
        return Theme.text
    }

    /// Linha de alta recente com o nome do agente na cor dele.
    private func infirmaryHistoryText(_ line: String) -> Text {
        if let dash = line.range(of: "— "),
           let alta = line.range(of: " teve alta",
                                 range: dash.upperBound..<line.endIndex) {
            let name = String(line[dash.upperBound..<alta.lowerBound])
            let prefix = String(line[..<dash.upperBound])
            let suffix = String(line[alta.lowerBound...])
            return Text(prefix).foregroundColor(Theme.muted)
                + Text(name).fontWeight(.semibold)
                    .foregroundColor(agentIdentityColor(name: name))
                + Text(suffix).foregroundColor(Theme.muted)
        }
        return Text(line).foregroundColor(Theme.muted)
    }

    /// Painel da Enfermaria: internados, motivo, tentativas, próxima
    /// tentativa, reconexão manual/automática e histórico de altas.
    @ViewBuilder
    private var infirmaryPanel: some View {
        if store.infirmaryPanelVisible {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "cross.case.fill").foregroundStyle(Color(hex: 0xE57C7C))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Enfermaria").font(.system(size: 15, weight: .bold, design: .rounded))
                        Text(store.infirmaryRecords.isEmpty
                             ? "Ninguém internado"
                             : "\(store.infirmaryRecords.count) agente(s) com modelo fora do ar")
                            .font(.system(size: 11)).foregroundStyle(Theme.muted)
                    }
                    Spacer()
                    Button { store.infirmaryPanelVisible = false } label: {
                        Image(systemName: "xmark.circle.fill").font(.system(size: 17)).foregroundStyle(Theme.muted)
                    }
                    .buttonStyle(.plain)
                }
                Text("Modelo fora do ar interna aqui, não no descanso. A reconexão testa o modelo ativo e depois cada outro modelo cadastrado, até acabar as alternativas; se um responder, ele vira o ativo e o agente tem alta.")
                    .font(.system(size: 11)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                Toggle("Reconexão automática", isOn: Binding(
                    get: { store.infirmaryConfig.autoReconnect },
                    set: { value in
                        var config = store.infirmaryConfig
                        config.autoReconnect = value
                        store.updateInfirmaryConfig(config)
                    }))
                    .font(.system(size: 12))
                HStack(spacing: 8) {
                    Text("Intervalo base").font(.system(size: 12)).foregroundStyle(Theme.muted)
                    Picker("Intervalo base", selection: Binding(
                        get: { store.infirmaryConfig.baseIntervalMinutes },
                        set: { value in
                            var config = store.infirmaryConfig
                            config.baseIntervalMinutes = value
                            store.updateInfirmaryConfig(config)
                        })) {
                        Text("1 min").tag(1)
                        Text("5 min").tag(5)
                        Text("15 min").tag(15)
                    }
                    .labelsHidden().pickerStyle(.menu).frame(width: 90)
                    Text("espera: base, 5x, 15x, 30x…")
                        .font(.system(size: 11)).foregroundStyle(Theme.muted)
                    Spacer()
                    if !store.infirmaryRecords.isEmpty {
                        Button("Reconectar todos") { store.reconnectAllInfirmary() }
                            .buttonStyle(ChromeButton(primary: true))
                    }
                }
                Divider().overlay(Theme.line)
                ThinScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        if store.infirmaryRecords.isEmpty {
                            Text("Quando um modelo ficar fora do ar (provedor parado ou erro), o agente vem para cá e a Enfermaria tenta reconectar sozinha.")
                                .font(.system(size: 12)).foregroundStyle(Theme.muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        ForEach(store.infirmaryRecords) { record in
                            VStack(alignment: .leading, spacing: 5) {
                                HStack(spacing: 7) {
                                    Circle().fill(Color(hex: 0xE57C7C)).frame(width: 8, height: 8)
                                    Text(record.agentName).font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(agentIdentityColor(name: record.agentName))
                                    Spacer(minLength: 0)
                                    Button("Reconectar agora") {
                                        store.reconnectNow(agentID: record.agentID)
                                    }
                                    .buttonStyle(ChromeButton(primary: true))
                                }
                                Text("Motivo: \(record.reason)")
                                    .font(.system(size: 11)).foregroundStyle(Theme.muted)
                                    .fixedSize(horizontal: false, vertical: true)
                                Text("Modelo: \(record.modelLabel)")
                                    .font(.system(size: 11)).foregroundStyle(Theme.muted).lineLimit(1)
                                Text("Internado desde \(record.admittedAt.formatted(date: .abbreviated, time: .shortened)) · tentativas: \(record.attempts) em \(record.cycles) ciclo(s)")
                                    .font(.system(size: 11)).foregroundStyle(Theme.muted)
                                if let next = record.nextAttemptAt {
                                    Text(store.infirmaryConfig.autoReconnect
                                         ? "Próxima tentativa automática: \(next.formatted(date: .omitted, time: .shortened))"
                                         : "Automática desligada — use Reconectar agora.")
                                        .font(.system(size: 11)).foregroundStyle(Color(hex: 0xE5B676))
                                }
                                ForEach(Array(record.history.suffix(4)), id: \.self) { line in
                                    Text(line).font(.system(size: 10, design: .monospaced))
                                        .foregroundStyle(Theme.muted)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            .padding(9)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Theme.panelLight, in: RoundedRectangle(cornerRadius: 9))
                        }
                        if !store.infirmaryHistory.isEmpty {
                            Divider().overlay(Theme.line)
                            Text("ALTAS RECENTES")
                                .font(.system(size: 10, weight: .bold, design: .monospaced))
                                .foregroundStyle(Theme.muted)
                            ForEach(Array(store.infirmaryHistory.prefix(8)), id: \.self) { line in
                                infirmaryHistoryText(line).font(.system(size: 11))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
            }
            .padding(14)
            .frame(width: 370)
            .frame(maxHeight: .infinity)
            .background(Theme.panel.opacity(0.97), in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color(hex: 0xE57C7C).opacity(0.45), lineWidth: 1))
            .shadow(color: .black.opacity(0.45), radius: 18, y: 8)
            .padding(12)
            .transition(.move(edge: .leading).combined(with: .opacity))
        }
    }

    /// Linha de tarefa com ações: repetir, adicionar instruções,
    /// delegar, interromper/cancelar, copiar e remover.
    @ViewBuilder
    private func taskRow(agent: Agent, task: AgentTask) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Circle().fill(taskColor(task.status)).frame(width: 7, height: 7)
                Text(task.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 0)
                Text(task.status.rawValue)
                    .font(.system(size: 10, design: .monospaced)).foregroundStyle(Theme.muted)
            }
            if let from = task.delegatedFrom {
                Text("Delegada de \(from)").font(.system(size: 10)).foregroundStyle(Theme.muted)
            }
            if let link = ceoMissionLinkText(task) {
                Text(link).font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Theme.accent).lineLimit(2)
            }
            if let refs = task.references, !refs.isEmpty {
                Text("Referência: " + refs.map { $0.name }.joined(separator: ", "))
                    .font(.system(size: 10)).foregroundStyle(Theme.accent).lineLimit(1)
            }
            if !task.result.isEmpty {
                Text(task.result)
                    .font(.system(size: 11)).foregroundStyle(Theme.muted).lineLimit(3)
            }
            HStack(spacing: 10) {
                Button {
                    taskDetailsAgentID = agent.id
                    taskDetailsTaskID = task.id
                } label: { Label("Detalhes", systemImage: "list.bullet.rectangle") }
                .help("Detalhes da tarefa: log do que o agente está fazendo")
                .accessibilityLabel("Detalhes da tarefa")
                if !task.isCEOMissionParent,
                   task.status == .done || task.status == .failed
                    || task.status == .denied || task.status == .interrupted {
                    Button {
                        store.repeatTask(agentID: agent.id, taskID: task.id)
                    } label: { Image(systemName: "arrow.clockwise") }
                    .help("Repetir tarefa")
                    .accessibilityLabel("Repetir tarefa")
                }
                if !task.isCEOMissionParent {
                Button {
                    extraInstructionTaskID = extraInstructionTaskID == task.id ? nil : task.id
                    extraInstructionText = ""
                } label: { Image(systemName: "text.append") }
                .help(task.status == .pending
                      ? "Adicionar instruções antes de executar"
                      : "Adicionar instruções (nova execução com acréscimo)")
                .accessibilityLabel("Adicionar instruções")
                Menu {
                    ForEach(store.actors.filter { $0.id != agent.id }) { other in
                        Button(other.agent.name) {
                            store.delegateTask(fromAgentID: agent.id, taskID: task.id,
                                               toAgentID: other.id)
                        }
                    }
                } label: {
                    Image(systemName: "arrowshape.turn.up.right")
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help(task.status == .running
                      ? "Delegar (interrompe aqui e delega como pendente)"
                      : "Delegar para outro agente")
                .accessibilityLabel("Delegar tarefa")
                }
                if task.status == .running || task.status == .pending {
                    Button {
                        store.interruptTask(agentID: agent.id, taskID: task.id)
                    } label: {
                        Image(systemName: "stop.circle")
                    }
                    .foregroundStyle(Color(hex: 0xE57C7C))
                    .help(task.status == .running ? "Interromper tarefa" : "Cancelar tarefa")
                    .accessibilityLabel(task.status == .running ? "Interromper tarefa" : "Cancelar tarefa")
                }
                Button {
                    var text = task.instruction
                    if !task.result.isEmpty {
                        text += "\n\nResultado (\(task.status.rawValue)):\n\(task.result)"
                    }
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                    copiedTaskID = task.id
                } label: {
                    Image(systemName: copiedTaskID == task.id ? "checkmark" : "doc.on.doc")
                }
                .help(copiedTaskID == task.id ? "Copiado" : "Copiar tarefa (e resultado, se houver)")
                .accessibilityLabel("Copiar tarefa")
                Spacer(minLength: 0)
                Button {
                    store.removeTask(agentID: agent.id, taskID: task.id)
                } label: { Image(systemName: "xmark.circle") }
                .help("Remover tarefa")
                .accessibilityLabel("Remover tarefa")
            }
            .buttonStyle(.plain)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(Theme.accent)
            if extraInstructionTaskID == task.id {
                VStack(alignment: .leading, spacing: 6) {
                    MultilineTextField(placeholder: "Instruções adicionais…",
                                       text: $extraInstructionText, minLines: 2, maxLines: 4) {
                        guard !extraInstructionText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                        store.addInstructionsToTask(agentID: agent.id, taskID: task.id,
                                                    extra: extraInstructionText)
                        extraInstructionText = ""
                        extraInstructionTaskID = nil
                    }
                    HStack {
                        Button("Cancelar") { extraInstructionTaskID = nil }
                            .buttonStyle(ChromeButton())
                        Spacer()
                        Button(task.status == .pending ? "Adicionar à tarefa" : "Nova execução com acréscimo") {
                            store.addInstructionsToTask(agentID: agent.id, taskID: task.id,
                                                        extra: extraInstructionText)
                            extraInstructionText = ""
                            extraInstructionTaskID = nil
                        }
                        .buttonStyle(ChromeButton(primary: true))
                        .disabled(extraInstructionText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
        }
        .padding(8)
        .background(Theme.panelLight, in: RoundedRectangle(cornerRadius: 8))
    }

    /// Tentativas ligadas a uma tarefa-mãe de missão do CEO.
    private func ceoMissionAttempts(_ task: AgentTask) -> [(agent: Agent, task: AgentTask)] {
        guard task.isCEOMissionParent else { return [] }
        return store.actors.flatMap { actor in
            actor.agent.tasks
                .filter { $0.ceoMissionTaskID == task.id }
                .map { (agent: actor.agent, task: $0) }
        }.sorted { $0.task.createdAt < $1.task.createdAt }
    }

    private func ceoMissionLinkText(_ task: AgentTask) -> String? {
        if task.isCEOMissionParent {
            let attempts = ceoMissionAttempts(task)
            return attempts.isEmpty
                ? "Missão do CEO · aguardando tentativas"
                : "Missão do CEO · \(attempts.count) tentativa(s) ligada(s): "
                    + attempts.map { "\($0.agent.name) (\($0.task.ceoAttemptNumber ?? 1))" }
                        .joined(separator: ", ")
        }
        if task.ceoMissionTaskID != nil {
            let attempt = task.ceoAttemptNumber ?? 1
            return attempt >= 4
                ? "Ligada à missão do CEO · tentativa final do próprio CEO"
                : "Ligada à missão do CEO · tentativa \(attempt) de 3"
        }
        return nil
    }

    /// Setor e cargo do agente para a lista de tarefas, sem repetir
    /// quando os dois têm o mesmo nome (ex.: Design · Design).
    private func taskAgentSubtitle(_ agent: Agent) -> String {
        let sector = store.roomDisplayName(for: agent)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let declared = agent.declaredFunction
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let cargo = agent.isCEO ? "CEO"
            : (declared.isEmpty ? agent.role.rawValue : declared)
        var parts: [String] = []
        for part in [sector, cargo] where !part.isEmpty
            && !parts.contains(where: { $0.caseInsensitiveCompare(part) == .orderedSame }) {
            parts.append(part)
        }
        return parts.joined(separator: " · ")
    }

    private func taskFilterButton(_ filter: String) -> some View {
        Button {
            taskFilter = filter
        } label: {
            Text(filter)
                .font(.system(size: 11, weight: taskFilter == filter ? .bold : .medium))
                .foregroundStyle(taskFilter == filter ? Color.white : Theme.text)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 5)
                .background(taskFilter == filter ? Color.blue : Theme.panelLight,
                            in: RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Filtrar tarefas: \(filter)")
    }



    /// Função REAL do agente para a tela de fluxo: a função
    /// declarada que o Diretor digitou nas configurações dele,
    /// lida do cadastro vivo a cada desenho da tela. Renomear o
    /// agente ou mudar a função reflete na hora. Sem função
    /// declarada, diz isso — nunca a profissão fixa do catálogo
    /// (AgentRole), que não é a função de ninguém.
    private func flowAgentFunction(_ agent: Agent) -> String {
        let declared = agent.declaredFunction
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !declared.isEmpty { return declared }
        return agent.isCEO ? "CEO da empresa" : "função não declarada"
    }

    /// "Nome · função real" do agente existente nesta empresa.
    private func flowAgentLabel(_ agent: Agent) -> String {
        "\(agent.name) · \(flowAgentFunction(agent))"
    }

    /// Seletor compacto de agentes (reservas/pauta): botão com
    /// resumo dos escolhidos; abre lista com busca e rolagem,
    /// então 50 agentes não viram bagunça na tela.
    /// A identidade do seletor (pickerID) é fixa por campo e
    /// etapa: antes ela era montada dos escolhidos, então
    /// reservas e pauta vazias tinham a MESMA identidade e os
    /// dois popovers disputavam abrir/fechar, e marcar alguém
    /// mudava a identidade e fechava a lista na hora.
    private func flowAgentChips(pickerID: String,
                                selected: Set<UUID>,
                                emptyLabel: String = "Nenhum escolhido",
                                toggle: @escaping (UUID) -> Void) -> some View {
        let names = store.actors.filter { selected.contains($0.id) }
            .map { flowAgentLabel($0.agent) }
        let target = pickerID
        return Button {
            flowPickerSearch = ""
            flowPickerTarget = flowPickerTarget == target ? nil : target
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "person.2.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.accent)
                Text(names.isEmpty ? emptyLabel
                     : names.joined(separator: ", "))
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 4)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(Theme.muted)
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(Theme.panelLight, in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9)
                .stroke(Theme.line, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .foregroundStyle(Theme.text)
        .popover(isPresented: Binding(
            get: { flowPickerTarget == target },
            set: { if !$0 { flowPickerTarget = nil } }),
                 arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(Theme.muted)
                    TextField("Buscar agente…", text: $flowPickerSearch)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                }
                .padding(8)
                .background(Theme.panelLight, in: RoundedRectangle(cornerRadius: 8))
                ThinScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(store.actors.filter {
                            flowPickerSearch.isEmpty
                                || $0.agent.name.localizedCaseInsensitiveContains(flowPickerSearch)
                                || flowAgentFunction($0.agent)
                                    .localizedCaseInsensitiveContains(flowPickerSearch)
                        }, id: \.id) { actor in
                            Button { toggle(actor.id) } label: {
                                HStack(spacing: 8) {
                                    Circle()
                                        .fill(Color(hex: actor.agent.identityColor.hex))
                                        .frame(width: 9, height: 9)
                                    Text(actor.agent.name)
                                        .font(.system(size: 12, weight: .semibold))
                                    Text(flowAgentFunction(actor.agent))
                                        .font(.system(size: 10))
                                        .foregroundStyle(Theme.muted)
                                        .lineLimit(1).truncationMode(.tail)
                                    Spacer()
                                    if selected.contains(actor.id) {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(Theme.accent)
                                    }
                                }
                                .padding(.horizontal, 8).padding(.vertical, 6)
                                .background(selected.contains(actor.id)
                                            ? Color(hex: actor.agent.identityColor.hex).opacity(0.18)
                                            : Color.clear,
                                            in: RoundedRectangle(cornerRadius: 8))
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(Theme.text)
                        }
                    }
                }
                .frame(maxHeight: 260)
            }
            .padding(12)
            .frame(width: 300)
            .background(Theme.panel)
        }
    }

    /// Tela de Fluxo, no padrão da tela Empresa: cada fluxo é um
    /// cartão com as etapas em cadeia e o estado de cada uma.
    @ViewBuilder
    private var flowsPanel: some View {
        let entries: [(agent: Agent, task: AgentTask)] = store.actors.flatMap { actor in
            actor.agent.tasks.filter { $0.flowID != nil }
                .map { (agent: actor.agent, task: $0) }
        }
        // Fluxo vivo primeiro (executando, depois aguardando/
        // pausado), terminados depois, mais recentes antes.
        let flows = allFlows.sorted {
            ($0.isActive ? ($0.isRunning ? 0 : 1) : 2, $1.startedAt ?? .distantPast)
                < ($1.isActive ? ($1.isRunning ? 0 : 1) : 2, $0.startedAt ?? .distantPast)
        }
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "arrow.triangle.branch").foregroundStyle(Theme.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Fluxo").font(.system(size: 15, weight: .bold, design: .rounded))
                    Text("Linhas de produção: cada etapa só começa quando a anterior concluir")
                        .font(.system(size: 11)).foregroundStyle(Theme.muted)
                }
                Spacer()
                Button { editingFlowRoutineID = nil; flowNameDraft = ""; showingFlowForm = true } label: {
                    Label("Novo fluxo", systemImage: "plus.circle.fill")
                        .font(.system(size: 11, weight: .semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.accent)
                Button { showingFlows = false } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 17)).foregroundStyle(Theme.muted)
                }
                .buttonStyle(.plain)
            }
            HStack(spacing: 8) {
                flowStat("\(flows.count)", "Fluxos")
                flowStat("\(entries.filter { $0.task.status == .running }.count)", "Executando")
                flowStat("\(entries.filter { $0.task.status == .pending && $0.task.dependsOnTaskID != nil && $0.task.flowReleased != true }.count)", "Aguardando etapa")
                flowStat("\(entries.filter { $0.task.status == .done }.count)", "Concluídas")
                flowStat("\(entries.filter { $0.task.status == .failed }.count)", "Com erro")
            }
            if !store.flowRoutines.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(store.flowRoutines.contains { $0.isDraft == true } ? "Rascunhos e rotinas" : "Rotinas programadas")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Theme.accent)
                    ForEach(store.flowRoutines) { routine in
                        HStack(spacing: 8) {
                            Image(systemName: routine.isDraft == true ? "pencil.and.list.clipboard" : "clock.fill")
                                .foregroundStyle(routine.isDraft == true ? Color(hex: 0xE5B676) : Theme.accent)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(routine.name)
                                    .font(.system(size: 12, weight: .semibold))
                                    .lineLimit(1).truncationMode(.tail)
                                Text(routine.isDraft == true
                                     ? "RASCUNHO · em desenvolvimento · não roda · \(routine.steps.count) etapas"
                                     : "\(routine.scheduleLabel) · \(routine.steps.count) etapas")
                                    .font(.system(size: 10))
                                    .foregroundStyle(Theme.muted)
                                Text(routine.steps.map { step in
                                    store.actors.first(where: { $0.id == step.agentID })
                                        .map { flowAgentLabel($0.agent) }
                                        ?? "responsável não existe mais — edite para escolher"
                                }.joined(separator: " → "))
                                    .font(.system(size: 10))
                                    .foregroundStyle(routine.steps.contains { step in
                                        !store.actors.contains { $0.id == step.agentID }
                                    } ? Color(hex: 0xE57C7C) : Theme.muted)
                                    .lineLimit(1).truncationMode(.tail)
                            }
                            Spacer()
                            Button { editFlowRoutine(routine) } label: {
                                Image(systemName: "pencil")
                                    .font(.system(size: 12))
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(Theme.muted)
                            .help("Editar programação e etapas")
                            Button { store.runFlowRoutineNow(routine.id) } label: {
                                Image(systemName: "play.circle.fill")
                                    .font(.system(size: 15))
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(Theme.accent)
                            .help(routine.isDraft == true ? "Rodar este rascunho agora" : "Iniciar agora")
                            Toggle("", isOn: Binding(
                                get: { routine.isEnabled },
                                set: { store.setFlowRoutineEnabled(routine.id, $0) }))
                                .labelsHidden()
                                .toggleStyle(.switch)
                                .controlSize(.small)
                            Button { store.removeFlowRoutine(routine.id) } label: {
                                Image(systemName: "trash").font(.system(size: 11))
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(Color(hex: 0xE57C7C))
                        }
                        .padding(8)
                        .background(Theme.panelLight.opacity(0.55),
                                    in: RoundedRectangle(cornerRadius: 10))
                    }
                }
            }
            if allFlows.isEmpty && store.flowRoutines.isEmpty {
                Text("Nenhum fluxo ainda. Monte um em Novo fluxo, ou peça à CEO para montar a cadeia.")
                    .font(.system(size: 12)).foregroundStyle(Theme.muted)
            }
            ThinScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(flows, id: \.id) { flow in
                        let steps = flow.steps
                        VStack(alignment: .leading, spacing: 7) {
                            HStack(spacing: 6) {
                                Text(steps.first?.task.title ?? "Fluxo")
                                    .font(.system(size: 13, weight: .bold))
                                    .lineLimit(1).truncationMode(.tail)
                                Spacer()
                                let done = steps.filter { $0.task.status == .done }.count
                                Text("\(done)/\(steps.first?.task.flowTotal ?? steps.count)")
                                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                                    .foregroundStyle(Theme.accent)
                                Image(systemName: expandedFlowIDs.contains(flow.id)
                                      ? "chevron.up" : "chevron.down")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(Theme.muted)
                                if let flowID = steps.first?.task.flowID {
                                    let paused = steps.contains { $0.task.flowPaused == true }
                                    Button { store.retryWholeFlow(flowID) } label: {
                                        Image(systemName: "arrow.clockwise")
                                            .font(.system(size: 11))
                                    }.buttonStyle(.plain)
                                    .help("Tentar novamente o fluxo inteiro, desde a primeira etapa")
                                    if steps.contains(where: { $0.task.status == .pending || $0.task.status == .running }) {
                                        Button { store.setFlowPaused(flowID, paused: !paused) } label: {
                                            Image(systemName: paused ? "play.fill" : "pause.fill")
                                                .font(.system(size: 11))
                                        }.buttonStyle(.plain)
                                        .help(paused ? "Retomar fluxo" : "Pausar fluxo")
                                        Button { store.interruptFlow(flowID) } label: {
                                            Image(systemName: "stop.fill")
                                                .font(.system(size: 11))
                                        }.buttonStyle(.plain)
                                        .help("Interromper fluxo")
                                    }
                                    Button { store.deleteFlow(flowID) } label: {
                                        Image(systemName: "trash")
                                            .font(.system(size: 11))
                                            .foregroundStyle(.red.opacity(0.85))
                                    }.buttonStyle(.plain)
                                    .help("Excluir fluxo")
                                }
                            }
                            if flow.isActive {
                                HStack(spacing: 6) {
                                    if flow.isRunning, let agent = flow.current?.agent {
                                        BrowsingDots(agents: [agent])
                                    } else {
                                        Circle().fill(Color(hex: 0xE5B676))
                                            .frame(width: 5, height: 5)
                                    }
                                    Text("Fluxo \(flowStateLabel(flow)) — Etapa \(flow.stepNumber) de \(flow.total)")
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundStyle(Theme.accent)
                                        .lineLimit(1)
                                    if let elapsed = flowElapsedLabel(flow) {
                                        Text(elapsed)
                                            .font(.system(size: 10))
                                            .foregroundStyle(Theme.muted)
                                    }
                                    Spacer(minLength: 4)
                                    if let current = flow.current {
                                        Text(flowAgentLabel(current.agent))
                                            .font(.system(size: 10, weight: .bold))
                                            .foregroundStyle(Color(hex: current.agent.identityColor.hex))
                                            .lineLimit(1).truncationMode(.tail)
                                    }
                                }
                                // Progresso por etapa: concluída cheia,
                                // atual na cor do responsável, próxima apagada.
                                HStack(spacing: 4) {
                                    ForEach(Array(steps.enumerated()), id: \.element.task.id) { index, entry in
                                        Capsule()
                                            .fill(entry.task.status == .done
                                                  ? Color(hex: 0x7CD6BD)
                                                  : (index == flow.currentIndex
                                                     ? Color(hex: entry.agent.identityColor.hex)
                                                     : Theme.line))
                                            .frame(height: 5)
                                            .opacity(index == flow.currentIndex
                                                     || entry.task.status == .done ? 1 : 0.45)
                                    }
                                }
                            }
                            if expandedFlowIDs.contains(flow.id) {
                            ForEach(Array(steps.enumerated()), id: \.element.task.id) { index, entry in
                                HStack(spacing: 7) {
                                    Group {
                                        if entry.task.status == .done {
                                            Image(systemName: "checkmark")
                                                .font(.system(size: 10, weight: .bold))
                                        } else if entry.task.status == .failed
                                                    || entry.task.status == .denied
                                                    || entry.task.status == .interrupted {
                                            Image(systemName: "xmark")
                                                .font(.system(size: 10, weight: .bold))
                                        } else {
                                            Text("\(entry.task.flowStep ?? 0)")
                                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                                        }
                                    }
                                        .frame(width: 20, height: 20)
                                        .background(Color(hex: entry.agent.identityColor.hex).opacity(0.3),
                                                    in: Circle())
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text("\(flowAgentLabel(entry.agent)) — \(entry.task.title)")
                                            .font(.system(size: 12, weight: .semibold))
                                            .lineLimit(1).truncationMode(.tail)
                                        Text(flowStepState(entry.task))
                                            .font(.system(size: 10))
                                            .foregroundStyle(Theme.muted)
                                            .lineLimit(1).truncationMode(.tail)
                                    }
                                    Spacer(minLength: 4)
                                    if flow.isActive && index == flow.currentIndex {
                                        Text(flow.isRunning ? "agora" : "próxima")
                                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                                            .foregroundStyle(Color(hex: entry.agent.identityColor.hex))
                                    }
                                    Circle().fill(taskColor(entry.task.status))
                                        .frame(width: 7, height: 7)
                                }
                                .padding(7)
                                .background(Color(hex: entry.agent.identityColor.hex)
                                                .opacity(flow.isActive && index == flow.currentIndex ? 0.28 : 0.12),
                                            in: RoundedRectangle(cornerRadius: 9))
                                .overlay(RoundedRectangle(cornerRadius: 9)
                                    .stroke(Color(hex: entry.agent.identityColor.hex)
                                                .opacity(flow.isActive && index == flow.currentIndex ? 1 : 0.55),
                                            lineWidth: flow.isActive && index == flow.currentIndex ? 2 : 1))
                                .opacity(flow.isActive && index > flow.currentIndex ? 0.55 : 1)
                                .contentShape(RoundedRectangle(cornerRadius: 9))
                                .onTapGesture {
                                    flowDetailsID = flow.id
                                    flowDetailsStepID = entry.task.id
                                }
                                .help("Ver detalhes desta etapa")
                            }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .background(Theme.panelLight.opacity(flow.isActive ? 0.85 : 0.55),
                                    in: RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12)
                            .stroke(flow.isActive ? Theme.accent.opacity(0.8) : Theme.line,
                                    lineWidth: flow.isActive ? 2 : 1))
                        .contentShape(RoundedRectangle(cornerRadius: 12))
                        .onTapGesture {
                            if expandedFlowIDs.contains(flow.id) {
                                expandedFlowIDs.remove(flow.id)
                            } else {
                                expandedFlowIDs.insert(flow.id)
                            }
                        }
                        .help(expandedFlowIDs.contains(flow.id)
                              ? "Compactar fluxo" : "Expandir fluxo")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(14)
        .frame(width: 540)
        .frame(maxHeight: .infinity)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.line, lineWidth: 1))
        .shadow(color: .black.opacity(0.35), radius: 18, y: 6)
        .padding(12)
        .transition(.opacity)
    }


    /// Arquivos citados no resultado/log de uma etapa que existem
    /// de verdade — inclusive artefato entregue mesmo com erro
    /// no fechamento (thumbnail salva, etapa marcada Erro).
    private func flowFilePaths(_ task: AgentTask) -> [String] {
        var found: [String] = []
        let texts = [task.result] + (task.log ?? []).map(\.text)
        for text in texts {
            for line in text.components(separatedBy: .newlines) {
                guard let start = line.range(of: "/Users/") else { continue }
                var path = String(line[start.lowerBound...])
                    .trimmingCharacters(in: .whitespaces)
                for suffix in [" (origem:", " —", " ·"] {
                    if let cut = path.range(of: suffix) {
                        path = String(path[..<cut.lowerBound])
                    }
                }
                path = path.trimmingCharacters(
                    in: CharacterSet(charactersIn: " \t\"'.,;)"))
                var isDir: ObjCBool = false
                if FileManager.default.fileExists(atPath: path,
                                                   isDirectory: &isDir),
                   !isDir.boolValue, !found.contains(path) {
                    found.append(path)
                }
            }
        }
        return found
    }

    /// Detalhes do fluxo: o que está acontecendo, responsável de
    /// cada etapa, erro declarado com artefato entregue e
    /// tentar novamente sem repetir etapa concluída. Ao vivo:
    /// lê allFlows a cada redesenho enquanto o fluxo roda.
    @ViewBuilder
    private func flowDetailsPanel(_ flow: FlowProgress) -> some View {
        let failed = flow.steps.first {
            $0.task.status == .failed || $0.task.status == .denied
                || $0.task.status == .interrupted
        }
        // Etapa expandida só quando clicada; clicar de novo recolhe.
        let selected = flow.steps.first { $0.task.id == flowDetailsStepID }
        let routine = store.flowRoutines.first { $0.name == flow.name }
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Button {
                    flowDetailsID = nil
                    flowDetailsStepID = nil
                } label: {
                    Label("Voltar", systemImage: "chevron.left")
                        .font(.system(size: 11, weight: .semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Detalhes do fluxo")
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                    Text(flow.name)
                        .font(.system(size: 11)).foregroundStyle(Theme.muted)
                        .lineLimit(1).truncationMode(.tail)
                }
                Spacer()
                Button {
                    flowDetailsID = nil
                    flowDetailsStepID = nil
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 17)).foregroundStyle(Theme.muted)
                }
                .buttonStyle(.plain)
            }
            HStack(spacing: 6) {
                if flow.isRunning, let agent = flow.current?.agent {
                    BrowsingDots(agents: [agent])
                } else {
                    Circle().fill(flow.isActive
                                  ? Color(hex: 0xE5B676)
                                  : (failed != nil
                                     ? Color(hex: 0xE57C7C)
                                     : Color(hex: 0x7CD6BD)))
                        .frame(width: 6, height: 6)
                }
                Text(flow.isActive
                     ? "Fluxo \(flowStateLabel(flow)) — Etapa \(flow.stepNumber) de \(flow.total)"
                     : (failed != nil
                        ? "Fluxo parado com erro na etapa \(failed?.task.flowStep ?? 0) de \(flow.total)"
                        : "Fluxo concluído — \(flow.doneCount) de \(flow.total) etapas"))
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Theme.accent)
                if let elapsed = flowElapsedLabel(flow) {
                    Text(elapsed).font(.system(size: 10))
                        .foregroundStyle(Theme.muted)
                }
                Spacer(minLength: 4)
            }
            HStack(spacing: 8) {
                if flow.isActive {
                    Button { store.setFlowPaused(flow.id, paused: !flow.isPaused) } label: {
                        Label(flow.isPaused ? "Retomar" : "Pausar",
                              systemImage: flow.isPaused ? "play.fill" : "pause.fill")
                            .font(.system(size: 11, weight: .semibold)).lineLimit(1).fixedSize()
                    }
                    .buttonStyle(ChromeButton())
                    Button { store.interruptFlow(flow.id) } label: {
                        Label("Interromper", systemImage: "stop.fill")
                            .font(.system(size: 11, weight: .semibold)).lineLimit(1).fixedSize()
                    }
                    .buttonStyle(ChromeButton())
                }
                Button {
                    // Reutilizar: novo fluxo editável a partir deste,
                    // sem alterar o original.
                    flowDrafts = flow.steps.map { entry in
                        (entry.agent.id, entry.task.instruction,
                         Set(entry.task.flowReserveAgentIDs ?? []),
                         !(entry.task.flowPautaAgentIDs ?? []).isEmpty,
                         Set(entry.task.flowPautaAgentIDs ?? []),
                         entry.task.flowStartHour != nil, Date())
                    }
                    if flowDrafts.count < 2 {
                        flowDrafts.append((nil, "", [], false, [], false, Date()))
                    }
                    editingFlowRoutineID = nil
                    flowNameDraft = flow.name
                    flowDetailsID = nil
                    showingFlowForm = true
                } label: {
                    Label("Reutilizar", systemImage: "doc.on.doc")
                        .font(.system(size: 11, weight: .semibold)).lineLimit(1).fixedSize()
                }
                .buttonStyle(ChromeButton())
                .help("Refazer este fluxo como um novo fluxo, com configurações diferentes")
                Button {
                    // Editar fluxo: editor completo preenchido com
                    // as etapas atuais — alterar tarefa/responsável,
                    // adicionar/inserir/remover etapas e dependências.
                    // Vale para as próximas execuções; no fluxo em
                    // funcionamento, editar/inserir/remover etapa não
                    // executada nos detalhes vale já, sem repetir
                    // concluídas nem apagar histórico.
                    flowDrafts = flow.steps.map { entry in
                        (entry.agent.id, entry.task.instruction,
                         Set(entry.task.flowReserveAgentIDs ?? []),
                         !(entry.task.flowPautaAgentIDs ?? []).isEmpty,
                         Set(entry.task.flowPautaAgentIDs ?? []),
                         entry.task.flowStartHour != nil, Date())
                    }
                    if flowDrafts.count < 2 {
                        flowDrafts.append((nil, "", [], false, [], false, Date()))
                    }
                    editingFlowRoutineID = nil
                    flowNameDraft = flow.name
                    showingFlowForm = true
                } label: {
                    Label("Editar fluxo", systemImage: "pencil")
                        .font(.system(size: 11, weight: .semibold)).lineLimit(1).fixedSize()
                }
                .buttonStyle(ChromeButton(primary: true))
                .help("Editar etapas, responsáveis e dependências deste fluxo")
                Button { store.retryWholeFlow(flow.id) } label: {
                    Label("Tentar fluxo inteiro", systemImage: "arrow.triangle.2.circlepath")
                        .font(.system(size: 11, weight: .semibold)).lineLimit(1).fixedSize()
                }
                .buttonStyle(ChromeButton())
                .help("Repete o fluxo inteiro desde a primeira etapa, na ordem")
                if let failed {
                    Button {
                        store.retryFlowStep(agentID: failed.agent.id,
                                            taskID: failed.task.id)
                    } label: {
                        Label("Tentar novamente", systemImage: "arrow.clockwise")
                            .font(.system(size: 11, weight: .semibold)).lineLimit(1).fixedSize()
                    }
                    .buttonStyle(ChromeButton(primary: true))
                    .help("Repete só a etapa que falhou, com permissão normal; etapa concluída não repete")
                }
            }
            Text((routine.map { "Programação: \($0.scheduleLabel)" }
                  ?? "Execução avulsa, sem programação")
                 + (flow.startedAt.map {
                     " · começou em \($0.formatted(date: .abbreviated, time: .shortened))"
                   } ?? ""))
                .font(.system(size: 10)).foregroundStyle(Theme.muted)
            ThinScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(flow.steps.enumerated()),
                            id: \.element.task.id) { index, entry in
                        let isSelected = selected?.task.id == entry.task.id
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 7) {
                                Group {
                                    if entry.task.status == .done {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 10, weight: .bold))
                                    } else if entry.task.status == .failed
                                                || entry.task.status == .denied
                                                || entry.task.status == .interrupted {
                                        Image(systemName: "xmark")
                                            .font(.system(size: 10, weight: .bold))
                                    } else {
                                        Text("\(entry.task.flowStep ?? index + 1)")
                                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                                    }
                                }
                                .frame(width: 20, height: 20)
                                .background(Color(hex: entry.agent.identityColor.hex).opacity(0.3),
                                            in: Circle())
                                VStack(alignment: .leading, spacing: 1) {
                                    Text("Etapa \(entry.task.flowStep ?? index + 1) · \(flowAgentLabel(entry.agent))")
                                        .font(.system(size: 12, weight: .bold))
                                        .foregroundStyle(Color(hex: entry.agent.identityColor.hex))
                                        .lineLimit(1).truncationMode(.tail)
                                    Text(entry.task.title)
                                        .font(.system(size: 11))
                                        .lineLimit(1).truncationMode(.tail)
                                    Text(flowStepState(entry.task)
                                         + " · criada \(entry.task.createdAt.formatted(date: .omitted, time: .shortened))"
                                         + (entry.task.finishedAt.map {
                                             " · terminou \($0.formatted(date: .omitted, time: .shortened))"
                                           } ?? ""))
                                        .font(.system(size: 10))
                                        .foregroundStyle(Theme.muted)
                                        .lineLimit(1).truncationMode(.tail)
                                }
                                Spacer(minLength: 4)
                                if flow.isActive && index == flow.currentIndex {
                                    Text(flow.isRunning ? "agora" : "próxima")
                                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                                        .foregroundStyle(Color(hex: entry.agent.identityColor.hex))
                                }
                                Circle().fill(taskColor(entry.task.status))
                                    .frame(width: 7, height: 7)
                                Image(systemName: isSelected
                                      ? "chevron.up" : "chevron.down")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(Theme.muted)
                            }
                            .contentShape(Rectangle())
                            .onTapGesture {
                                withAnimation(.easeInOut(duration: 0.18)) {
                                    flowDetailsStepID = isSelected
                                        ? nil : entry.task.id
                                }
                            }
                            if isSelected {
                                flowStepDetail(entry.agent, entry.task)
                                HStack(spacing: 8) {
                                    Button {
                                        editStepID = entry.task.id
                                        editStepText = entry.task.instruction
                                        editStepAgentID = entry.agent.id
                                        editStepMessage = nil
                                    } label: {
                                        Label("Editar etapa",
                                              systemImage: "pencil")
                                            .font(.system(size: 11, weight: .semibold))
                                            .lineLimit(1).fixedSize()
                                    }
                                    .buttonStyle(ChromeButton(compact: true))
                                    .help("Editar tarefa e responsável; vale para a próxima leva, ou já nesta se ainda não executou")
                                    Button {
                                        insertAfterStep = entry.task.flowStep ?? index + 1
                                        insertStepAgentID = entry.agent.id
                                        insertStepText = ""
                                    } label: {
                                        Label("Inserir etapa depois desta",
                                              systemImage: "plus.circle")
                                            .font(.system(size: 11, weight: .semibold))
                                    }
                                    .buttonStyle(ChromeButton(compact: true))
                                    if entry.task.status == .pending
                                        || entry.task.status == .failed {
                                        Button {
                                            _ = store.removeFlowStep(
                                                agentID: entry.agent.id,
                                                taskID: entry.task.id)
                                        } label: {
                                            Label("Remover esta etapa",
                                                  systemImage: "minus.circle")
                                                .font(.system(size: 11, weight: .semibold))
                                        }
                                        .buttonStyle(ChromeButton(compact: true))
                                        .help("Remove só etapa ainda não executada; a seguinte religa na anterior")
                                    }
                                }
                                if editStepID == entry.task.id {
                                    VStack(alignment: .leading, spacing: 6) {
                                        Menu {
                                            ForEach(store.actors) { actor in
                                                Button(flowAgentLabel(actor.agent)) {
                                                    editStepAgentID = actor.id
                                                }
                                            }
                                        } label: {
                                            Text(store.actors.first {
                                                $0.id == editStepAgentID
                                            }.map { flowAgentLabel($0.agent) }
                                                 ?? "Escolher responsável")
                                                .font(.system(size: 11, weight: .semibold))
                                        }
                                        TextField("Tarefa desta etapa",
                                                  text: $editStepText, axis: .vertical)
                                            .textFieldStyle(AppTextFieldStyle())
                                            .lineLimit(3...6)
                                        HStack(spacing: 8) {
                                            Button("Salvar edição") {
                                                if let agentID = editStepAgentID {
                                                    editStepMessage = store.editFlowStep(
                                                        agentID: entry.agent.id,
                                                        taskID: entry.task.id,
                                                        newAgentID: agentID,
                                                        instruction: editStepText)
                                                }
                                            }
                                            .buttonStyle(ChromeButton(primary: true, compact: true))
                                            Button("Cancelar") { editStepID = nil }
                                                .buttonStyle(ChromeButton(compact: true))
                                        }
                                        if let editStepMessage {
                                            Text(editStepMessage)
                                                .font(.system(size: 10, weight: .semibold))
                                                .foregroundStyle(Theme.accent)
                                        }
                                    }
                                }
                                if insertAfterStep == (entry.task.flowStep ?? index + 1) {
                                    VStack(alignment: .leading, spacing: 6) {
                                        Menu {
                                            ForEach(store.actors) { actor in
                                                Button(flowAgentLabel(actor.agent)) {
                                                    insertStepAgentID = actor.id
                                                }
                                            }
                                        } label: {
                                            Text(store.actors.first {
                                                $0.id == insertStepAgentID
                                            }.map { flowAgentLabel($0.agent) }
                                                 ?? "Escolher responsável")
                                                .font(.system(size: 11, weight: .semibold))
                                        }
                                        TextField("O que a nova etapa deve fazer",
                                                  text: $insertStepText, axis: .vertical)
                                            .textFieldStyle(AppTextFieldStyle())
                                            .lineLimit(2...4)
                                        HStack(spacing: 8) {
                                            Button("Inserir etapa") {
                                                if let agentID = insertStepAgentID {
                                                    _ = store.insertFlowStep(
                                                        flowID: flow.id,
                                                        afterStep: insertAfterStep ?? 0,
                                                        agentID: agentID,
                                                        instruction: insertStepText)
                                                }
                                                insertAfterStep = nil
                                            }
                                            .buttonStyle(ChromeButton(primary: true, compact: true))
                                            .disabled(insertStepAgentID == nil
                                                      || insertStepText
                                                        .trimmingCharacters(in: .whitespacesAndNewlines)
                                                        .isEmpty)
                                            Button("Cancelar") { insertAfterStep = nil }
                                                .buttonStyle(ChromeButton(compact: true))
                                        }
                                    }
                                }
                            }
                        }
                        .padding(9)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color(hex: entry.agent.identityColor.hex)
                                        .opacity(isSelected ? 0.22 : 0.10),
                                    in: RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10)
                            .stroke(Color(hex: entry.agent.identityColor.hex)
                                        .opacity(isSelected ? 1 : 0.45),
                                    lineWidth: isSelected ? 2 : 1))
                        .contentShape(RoundedRectangle(cornerRadius: 10))
                        .onTapGesture { flowDetailsStepID = entry.task.id }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(14)
        .frame(width: 560)
        .frame(maxHeight: .infinity)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14)
            .stroke(Theme.accent.opacity(0.7), lineWidth: 1))
        .shadow(color: .black.opacity(0.4), radius: 18, y: 6)
        .padding(12)
        .transition(.move(edge: .leading).combined(with: .opacity))
    }

    /// O que aconteceu numa etapa: pedido, erro/conclusão,
    /// arquivos entregues e log, com tentar novamente no erro.
    @ViewBuilder
    private func flowStepDetail(_ agent: Agent, _ task: AgentTask) -> some View {
        let files = flowFilePaths(task)
        let isError = task.status == .failed || task.status == .denied
            || task.status == .interrupted
        VStack(alignment: .leading, spacing: 7) {
            Divider().overlay(Theme.line)
            Text(task.instruction)
                .font(.system(size: 11)).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            if !task.result.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    Text(isError ? "O QUE ACONTECEU" : "CONCLUSÃO")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundStyle(isError ? Color(hex: 0xE57C7C)
                                                 : Color(hex: agent.identityColor.hex))
                    Text(task.result)
                        .font(.system(size: 11))
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                .padding(9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.panelLight, in: RoundedRectangle(cornerRadius: 9))
            }
            if !files.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    Text(isError ? "ARTEFATO ENTREGUE MESMO COM ERRO"
                                 : "ARQUIVOS ENTREGUES")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundStyle(Color(hex: 0x7CD6BD))
                    ForEach(files, id: \.self) { path in
                        Text(path)
                            .font(.system(size: 10, design: .monospaced))
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                }
            }
            if isError {
                Button {
                    store.retryFlowStep(agentID: agent.id, taskID: task.id)
                } label: {
                    Label("Tentar novamente esta etapa",
                          systemImage: "arrow.clockwise")
                        .font(.system(size: 11, weight: .semibold))
                }
                .buttonStyle(ChromeButton(primary: true))
                .help("Volta esta etapa para a fila com permissão normal; etapas concluídas não repetem")
            }
            if let entries = task.log, !entries.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("LOG DA ETAPA")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundStyle(Theme.muted)
                    ForEach(entries) { entry in
                        HStack(alignment: .firstTextBaseline, spacing: 7) {
                            Text(entry.at.formatted(date: .omitted, time: .standard))
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(Color(hex: agent.identityColor.hex))
                            Text(entry.text)
                                .font(.system(size: 11))
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                        }
                    }
                }
            }
        }
    }

    private func flowStat(_ value: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.system(size: 17, weight: .bold, design: .rounded))
            Text(label).font(.system(size: 10)).foregroundStyle(Theme.muted)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(Theme.panelLight, in: RoundedRectangle(cornerRadius: 10))
    }

    private func flowStepState(_ task: AgentTask) -> String {
        var parts: [String] = []
        if task.flowPaused == true && task.status == .pending {
            parts.append("fluxo pausado")
        }
        if task.dependsOnTaskID != nil && task.flowReleased != true
            && task.status == .pending {
            parts.append("aguardando \(task.dependsOnLabel ?? "etapa anterior")")
        } else {
            parts.append(task.status.rawValue)
        }
        if let hour = task.flowStartHour {
            parts.append(String(format: "início programado %02d:%02d",
                                hour, task.flowStartMinute ?? 0))
        }
        if let pauta = task.flowPautaAgentIDs, !pauta.isEmpty {
            let names = pauta.compactMap { id in
                store.actors.first(where: { $0.id == id })?.agent.name
            }
            parts.append("pauta com \(names.joined(separator: ", "))")
        }
        if let reserves = task.flowReserveAgentIDs, !reserves.isEmpty {
            let names = reserves.compactMap { id in
                store.actors.first(where: { $0.id == id })?.agent.name
            }
            parts.append("reserva: \(names.joined(separator: ", "))")
        }
        return parts.joined(separator: " · ")
    }

    /// Ajusta quantas execuções por dia: horário novo entra
    /// 3 horas depois do último (editável na lista).
    private func setFlowRoutineTimesCount(_ count: Int) {
        let target = min(max(count, 1), 12)
        while flowRoutineTimes.count < target {
            let last = flowRoutineTimes.last ?? Date()
            flowRoutineTimes.append(
                Calendar.current.date(byAdding: .hour, value: 3, to: last)
                    ?? last)
        }
        while flowRoutineTimes.count > target {
            flowRoutineTimes.removeLast()
        }
    }

    /// Resumo legível da programação escolhida no formulário.
    private var flowSchedulePreview: String {
        let calendar = Calendar.current
        let times = flowRoutineTimes.map {
            String(format: "%02d:%02d",
                   calendar.component(.hour, from: $0),
                   calendar.component(.minute, from: $0))
        }.sorted()
        let days: String
        if flowRoutineEveryDay {
            days = "Todo dia"
        } else {
            let order = [(2, "seg"), (3, "ter"), (4, "qua"), (5, "qui"),
                         (6, "sex"), (7, "sáb"), (1, "dom")]
            let names = order.filter {
                flowRoutineWeekdays.contains($0.0)
            }.map(\.1)
            days = names.isEmpty ? "Nenhum dia marcado"
                : names.joined(separator: ", ")
        }
        return times.count > 1
            ? "\(days) · \(times.count)x por dia às \(times.joined(separator: ", "))"
            : "\(days) às \(times.first ?? "--:--")"
    }

    private func resetFlowRoutineForm() {
        flowNameDraft = ""
        flowRoutineOn = false
        flowRoutineEveryDay = true
        flowRoutineTimes = [Date()]
        flowRoutineWeekdays = []
        editingFlowRoutineID = nil
    }

    /// Abre o formulário preenchido com a rotina existente para
    /// editar a programação (dias, vezes por dia, horários) e as
    /// etapas, sem criar rotina duplicada.
    private func editFlowRoutine(_ routine: FlowRoutine) {
        let calendar = Calendar.current
        editingFlowRoutineID = routine.id
        // Nome automático volta em branco (se refaz das etapas);
        // nome do Diretor aparece para ele manter ou trocar.
        flowNameDraft = routine.nameIsAutomatic == true ? "" : routine.name
        flowRoutineOn = true
        flowRoutineEveryDay = routine.weekdays.isEmpty
        flowRoutineWeekdays = Set(routine.weekdays)
        flowRoutineTimes = routine.scheduleTimes.map { time in
            calendar.date(bySettingHour: time.hour, minute: time.minute,
                          second: 0, of: Date()) ?? Date()
        }
        flowDrafts = routine.steps.map { step in
            let scheduled = step.startHour != nil
            let start = scheduled
                ? (calendar.date(bySettingHour: step.startHour ?? 9,
                                 minute: step.startMinute ?? 0,
                                 second: 0, of: Date()) ?? Date())
                : Date()
            let existing = Set(store.actors.map(\.id))
            let reserves = Set(step.reserves).intersection(existing)
            let pauta = Set(step.pauta).intersection(existing)
            return (step.agentID, step.instruction, reserves,
                    !pauta.isEmpty, pauta, scheduled, start)
        }
        if flowDrafts.count < 2 {
            flowDrafts.append((nil, "", [], false, [], false, Date()))
        }
        showingFlowForm = true
    }

    /// Rótulo de seção do Novo fluxo: diz de cara o que se
    /// escolhe ali, sem texto miúdo explicando o controle.
    private func flowFieldLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(Theme.text)
    }

    /// Escolha explícita de duas opções: as duas ficam
    /// visíveis, a escolhida destacada com check e borda na
    /// cor de destaque. Substitui toggle cujo ligado/desligado
    /// só se entendia lendo com calma.
    private func flowChoiceCard(title: String, subtitle: String,
                                icon: String, selected: Bool,
                                action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: selected
                      ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 14))
                    .foregroundStyle(selected ? Theme.accent : Theme.muted)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Image(systemName: icon)
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(selected ? Theme.accent : Theme.muted)
                        Text(title)
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(Theme.text)
                            .multilineTextAlignment(.leading)
                    }
                    Text(subtitle)
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.muted)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? Theme.accent.opacity(0.16) : Theme.panel,
                        in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10)
                .stroke(selected ? Theme.accent : Theme.line,
                        lineWidth: selected ? 1.5 : 1))
        }
        .buttonStyle(.plain)
    }

    /// Novo fluxo: etapas em cadeia, cada uma com seu agente.
    @ViewBuilder
    private var flowFormPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "arrow.triangle.branch").foregroundStyle(Theme.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(editingFlowRoutineID == nil ? "Novo fluxo" : "Editar rotina do fluxo")
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                    Text("Etapas em cadeia: a entrega de uma passa sozinha para a próxima.")
                        .font(.system(size: 11)).foregroundStyle(Theme.muted)
                }
                Spacer()
                Button { showingFlowForm = false; editingFlowRoutineID = nil } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 17)).foregroundStyle(Theme.muted)
                }
                .buttonStyle(.plain)
            }
            ThinScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    flowFieldLabel("Nome do fluxo (opcional)")
                    TextField("Deixe vazio e o sistema nomeia pelas etapas",
                              text: $flowNameDraft)
                        .textFieldStyle(AppTextFieldStyle())
                    if flowNameDraft.trimmingCharacters(
                        in: .whitespacesAndNewlines).isEmpty {
                        let preview = FlowRoutine.automaticName(
                            instructions: flowDrafts.map(\.text))
                        Text("Nome automático: \(preview)")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Theme.muted)
                    }
                    flowFieldLabel("Etapas do fluxo")
                    ForEach(flowDrafts.indices, id: \.self) { index in
                        // Cada etapa é um bloco próprio: cartão com
                        // borda (na cor do responsável, quando
                        // escolhido) e todos os campos dela dentro,
                        // sem misturar com a etapa vizinha.
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 6) {
                                Text("Etapa \(index + 1)")
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundStyle(Theme.accent)
                                Menu {
                                    ForEach(store.actors, id: \.id) { actor in
                                        Button {
                                            flowDrafts[index].agentID = actor.id
                                        } label: {
                                            Label(flowAgentLabel(actor.agent),
                                                  systemImage: flowDrafts[index].agentID == actor.id
                                                    ? "checkmark.circle.fill" : "circle")
                                        }
                                    }
                                } label: {
                                    HStack(spacing: 6) {
                                        if let chosen = store.actors.first(where: {
                                            $0.id == flowDrafts[index].agentID }) {
                                            Circle()
                                                .fill(Color(hex: chosen.agent.identityColor.hex))
                                                .frame(width: 9, height: 9)
                                            Text(chosen.agent.name)
                                                .font(.system(size: 12, weight: .bold))
                                            Text(flowAgentFunction(chosen.agent))
                                                .font(.system(size: 10, weight: .semibold))
                                                .foregroundStyle(Theme.muted)
                                                .lineLimit(1).truncationMode(.tail)
                                        } else {
                                            Text("Escolher responsável")
                                                .font(.system(size: 12, weight: .semibold))
                                                .foregroundStyle(Theme.muted)
                                        }
                                        Image(systemName: "chevron.up.chevron.down")
                                            .font(.system(size: 9, weight: .bold))
                                            .foregroundStyle(Theme.muted)
                                    }
                                    .padding(.horizontal, 10).padding(.vertical, 7)
                                    .background(Theme.panel,
                                                in: RoundedRectangle(cornerRadius: 9))
                                    .overlay(RoundedRectangle(cornerRadius: 9)
                                        .stroke(Theme.line, lineWidth: 1))
                                }
                                .menuStyle(.borderlessButton)
                                .fixedSize()
                                Spacer()
                                if flowDrafts.count > 2 {
                                    Button { flowDrafts.remove(at: index) } label: {
                                        Label("Remover etapa", systemImage: "trash")
                                            .font(.system(size: 10, weight: .semibold))
                                    }
                                    .buttonStyle(.plain)
                                    .foregroundStyle(Color(hex: 0xE57C7C))
                                    .help("Remover esta etapa do fluxo")
                                }
                            }
                            if let savedID = flowDrafts[index].agentID,
                               !store.actors.contains(where: { $0.id == savedID }) {
                                Text("O responsável salvo nesta etapa não existe mais nesta empresa. Escolha um agente real acima para salvar.")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(Color(hex: 0xE57C7C))
                            }
                            if store.actors.isEmpty {
                                Text("Nenhum agente nesta empresa ainda. Crie um agente para poder montar o fluxo.")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(Color(hex: 0xE57C7C))
                            }
                            if index > 0 {
                                HStack(spacing: 6) {
                                    Text("Começa depois de")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(Theme.muted)
                                    Button("anterior") {
                                        flowDepends[index] = [index]
                                    }
                                    .buttonStyle(ChromeButton(compact: true))
                                    Button("todas") {
                                        flowDepends[index] = Set(1...index)
                                    }
                                    .buttonStyle(ChromeButton(compact: true))
                                    ForEach(1...index, id: \.self) { step in
                                        let selected = (flowDepends[index] ?? [index])
                                            .contains(step)
                                        Button("\(step)") {
                                            var set = flowDepends[index] ?? [index]
                                            if selected { set.remove(step) }
                                            else { set.insert(step) }
                                            flowDepends[index] = set.isEmpty
                                                ? [index] : set
                                        }
                                        .buttonStyle(ChromeButton(primary: selected,
                                                                  compact: true))
                                        .help("Etapa \(step)")
                                    }
                                }
                            }
                            flowFieldLabel("O que esta etapa faz")
                            // Mesmo componente NSTextView dos outros
                            // campos multilinha: o TextEditor do
                            // SwiftUI, com a tela redesenhando sem
                            // parar, jogava o cursor para o fim ao
                            // digitar acento no meio do texto.
                            MultilineTextView(text: Binding(
                                get: { flowDrafts[index].text },
                                set: { flowDrafts[index].text = $0 }),
                                monospaced: false, fontSize: 12, onSubmit: nil)
                                .frame(height: 54)
                                .padding(6)
                                .background(Theme.panel, in: RoundedRectangle(cornerRadius: 8))
                                .overlay(RoundedRectangle(cornerRadius: 8)
                                    .stroke(Theme.line, lineWidth: 1))
                                .overlay(alignment: .topLeading) {
                                    if flowDrafts[index].text.isEmpty {
                                        Text("Descreva a tarefa desta etapa…")
                                            .font(.system(size: 12))
                                            .foregroundStyle(Theme.muted)
                                            .padding(.horizontal, 11)
                                            .padding(.vertical, 14)
                                            .allowsHitTesting(false)
                                    }
                                }
                            flowFieldLabel("Se o responsável não conseguir, quem assume?")
                            flowAgentChips(pickerID: "etapa-\(index)-reservas",
                                           selected: flowDrafts[index].reserves,
                                           emptyLabel: "Ninguém — sem reserva") { id in
                                if flowDrafts[index].reserves.contains(id) {
                                    flowDrafts[index].reserves.remove(id)
                                } else { flowDrafts[index].reserves.insert(id) }
                            }
                            flowFieldLabel("Como esta etapa trabalha")
                            HStack(alignment: .top, spacing: 8) {
                                flowChoiceCard(
                                    title: "Responsável executa direto",
                                    subtitle: "Ele recebe a tarefa e faz.",
                                    icon: "person.fill",
                                    selected: !flowDrafts[index].pautaOn) {
                                    flowDrafts[index].pautaOn = false
                                }
                                flowChoiceCard(
                                    title: "Decidem juntos em pauta",
                                    subtitle: "Reúnem e decidem antes de executar.",
                                    icon: "person.3.fill",
                                    selected: flowDrafts[index].pautaOn) {
                                    flowDrafts[index].pautaOn = true
                                }
                            }
                            flowFieldLabel("Quando esta etapa começa")
                            HStack(alignment: .top, spacing: 8) {
                                flowChoiceCard(
                                    title: index == 0
                                        ? "Logo ao iniciar o fluxo"
                                        : "Logo após a anterior concluir",
                                    subtitle: index == 0
                                        ? "Começa assim que o fluxo iniciar."
                                        : "Sem esperar horário nenhum.",
                                    icon: "play.fill",
                                    selected: !flowDrafts[index].scheduled) {
                                    flowDrafts[index].scheduled = false
                                }
                                flowChoiceCard(
                                    title: "Em horário programado",
                                    subtitle: "Só começa no horário ao lado.",
                                    icon: "clock.fill",
                                    selected: flowDrafts[index].scheduled) {
                                    flowDrafts[index].scheduled = true
                                }
                            }
                            if flowDrafts[index].scheduled {
                                HStack(spacing: 8) {
                                    Image(systemName: "clock")
                                        .foregroundStyle(Theme.accent)
                                    Text("Começa às")
                                        .font(.system(size: 11, weight: .semibold))
                                    DatePicker("", selection: Binding(
                                        get: { flowDrafts[index].startTime },
                                        set: { flowDrafts[index].startTime = $0 }),
                                               displayedComponents: .hourAndMinute)
                                        .labelsHidden()
                                    Text(index == 0
                                         ? "no dia em que o fluxo rodar"
                                         : "e espera a anterior concluir, se ela atrasar")
                                        .font(.system(size: 10))
                                        .foregroundStyle(Theme.muted)
                                    Spacer()
                                }
                                .padding(.horizontal, 10).padding(.vertical, 7)
                                .background(Theme.accent.opacity(0.12),
                                            in: RoundedRectangle(cornerRadius: 9))
                            }
                            if flowDrafts[index].pautaOn {
                                flowFieldLabel("Quem decide junto na pauta?")
                                flowAgentChips(pickerID: "etapa-\(index)-pauta",
                                               selected: flowDrafts[index].pauta,
                                               emptyLabel: "Ninguém escolhido ainda") { id in
                                    if flowDrafts[index].pauta.contains(id) {
                                        flowDrafts[index].pauta.remove(id)
                                    } else { flowDrafts[index].pauta.insert(id) }
                                }
                            }
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.panelLight.opacity(0.55),
                                    in: RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12)
                            .stroke(store.actors.first(where: {
                                        $0.id == flowDrafts[index].agentID
                                    }).map {
                                        Color(hex: $0.agent.identityColor.hex)
                                            .opacity(0.55)
                                    } ?? Theme.line,
                                    lineWidth: 1))
                    }
                    Button { flowDrafts.append((nil, "", [], false, [], false, Date())) } label: {
                        Label("Adicionar etapa", systemImage: "plus.circle.fill")
                            .font(.system(size: 12, weight: .bold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(Theme.panelLight,
                                        in: RoundedRectangle(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10)
                                .stroke(Theme.accent.opacity(0.5),
                                        style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.accent)
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                flowFieldLabel("Quando o fluxo começa")
                HStack(alignment: .top, spacing: 8) {
                    flowChoiceCard(
                        title: "Só quando eu iniciar",
                        subtitle: "Roda uma vez, quando você mandar.",
                        icon: "hand.tap.fill",
                        selected: !flowRoutineOn) {
                        flowRoutineOn = false
                    }
                    flowChoiceCard(
                        title: "Sozinho, na programação",
                        subtitle: "Repete nos dias e horários abaixo.",
                        icon: "calendar.badge.clock",
                        selected: flowRoutineOn) {
                        flowRoutineOn = true
                    }
                }
                if flowRoutineOn {
                    // Programação: todo dia ou dias da semana, e
                    // quantas vezes por dia, cada uma com horário.
                    HStack(spacing: 8) {
                        Text("Repetir:")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Theme.muted)
                        ForEach([(true, "Todo dia"),
                                 (false, "Dias da semana")], id: \.1) { everyDay, label in
                            Button { flowRoutineEveryDay = everyDay } label: {
                                Text(label)
                                    .font(.system(size: 11, weight: .bold))
                                    .padding(.horizontal, 10).padding(.vertical, 5)
                                    .background(flowRoutineEveryDay == everyDay
                                                ? Theme.accent.opacity(0.4)
                                                : Theme.panelLight,
                                                in: RoundedRectangle(cornerRadius: 8))
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(Theme.text)
                        }
                        Spacer()
                        Text("Vezes por dia:")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Theme.muted)
                        Stepper("\(flowRoutineTimes.count)x",
                                value: Binding(
                                    get: { flowRoutineTimes.count },
                                    set: { setFlowRoutineTimesCount($0) }),
                                in: 1...12)
                            .font(.system(size: 11, weight: .bold))
                            .fixedSize()
                    }
                    if !flowRoutineEveryDay {
                        HStack(spacing: 6) {
                            ForEach(Array(zip([2, 3, 4, 5, 6, 7, 1],
                                              ["seg", "ter", "qua", "qui",
                                               "sex", "sáb", "dom"])),
                                    id: \.0) { day, label in
                                Button {
                                    if flowRoutineWeekdays.contains(day) {
                                        flowRoutineWeekdays.remove(day)
                                    } else { flowRoutineWeekdays.insert(day) }
                                } label: {
                                    Text(label)
                                        .font(.system(size: 11, weight: .bold))
                                        .frame(width: 38, height: 24)
                                        .background(flowRoutineWeekdays.contains(day)
                                                    ? Theme.accent.opacity(0.4)
                                                    : Theme.panelLight,
                                                    in: RoundedRectangle(cornerRadius: 8))
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(Theme.text)
                            }
                        }
                        if flowRoutineWeekdays.isEmpty {
                            Text("Marque ao menos um dia da semana.")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(Color(hex: 0xE57C7C))
                        }
                    }
                    ForEach(flowRoutineTimes.indices, id: \.self) { index in
                        HStack(spacing: 8) {
                            Text(flowRoutineTimes.count > 1
                                 ? "\(index + 1)ª execução às:"
                                 : "Horário de início:")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Theme.muted)
                            DatePicker("", selection: Binding(
                                get: { flowRoutineTimes[index] },
                                set: { flowRoutineTimes[index] = $0 }),
                                       displayedComponents: .hourAndMinute)
                                .labelsHidden()
                            if flowRoutineTimes.count > 1 {
                                Button { flowRoutineTimes.remove(at: index) } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.system(size: 13))
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(Theme.muted)
                                .help("Remover este horário")
                            }
                            Spacer()
                        }
                    }
                    HStack(spacing: 6) {
                        Image(systemName: "repeat")
                            .font(.system(size: 10, weight: .bold))
                        Text(flowSchedulePreview)
                            .font(.system(size: 11, weight: .bold))
                    }
                    .foregroundStyle(Theme.accent)
                }
            }
            HStack(spacing: 8) {
                if flowDrafts.filter({
                    $0.agentID != nil
                        && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                }).count < 2 {
                    Text("Para salvar: responsável e tarefa em pelo menos 2 etapas.")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Theme.muted)
                } else if flowRoutineOn && !flowRoutineEveryDay
                            && flowRoutineWeekdays.isEmpty {
                    Text("Para salvar: marque ao menos um dia da semana.")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Theme.muted)
                }
                Spacer()
                Button("Cancelar") {
                    showingFlowForm = false
                    editingFlowRoutineID = nil
                }
                    .font(.system(size: 12, weight: .semibold))
                    .padding(.horizontal, 14).padding(.vertical, 7)
                    .background(Theme.panelLight,
                                in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8)
                        .stroke(Theme.line, lineWidth: 1))
                    .buttonStyle(.plain).foregroundStyle(Theme.text)
                Button {
                    let steps: [FlowRoutine.Step] = flowDrafts.enumerated().compactMap { index, draft in
                        guard let agentID = draft.agentID,
                              !draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        else { return nil }
                        let calendar = Calendar.current
                        return FlowRoutine.Step(
                            agentID: agentID, instruction: draft.text,
                            reserves: Array(draft.reserves),
                            pauta: draft.pautaOn ? Array(draft.pauta) : [],
                            startHour: draft.scheduled ? calendar.component(.hour, from: draft.startTime) : nil,
                            startMinute: draft.scheduled ? calendar.component(.minute, from: draft.startTime) : nil,
                            dependsOnSteps: Array(flowDepends[index] ?? (index > 0 ? [index] : [])).sorted())
                    }
                    let draftRoutine = FlowRoutine(
                        id: editingFlowRoutineID ?? UUID(),
                        name: FlowRoutine.resolvedName(
                            flowNameDraft,
                            instructions: steps.map(\.instruction)),
                        nameIsAutomatic: flowNameDraft.trimmingCharacters(
                            in: .whitespacesAndNewlines).isEmpty,
                        steps: steps, hour: 9, minute: 0,
                        isEnabled: false, isDraft: true)
                    if editingFlowRoutineID != nil {
                        store.updateFlowRoutine(draftRoutine)
                    } else {
                        store.saveFlowRoutine(draftRoutine)
                    }
                    showingFlowForm = false
                    showingFlows = true
                } label: {
                    Label("Salvar rascunho", systemImage: "pencil.and.list.clipboard")
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(Color(hex: 0xE5B676).opacity(0.18),
                                    in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8)
                            .stroke(Color(hex: 0xE5B676).opacity(0.6), lineWidth: 1))
                        .foregroundStyle(Color(hex: 0xE5B676))
                }
                .buttonStyle(.plain)
                .help("Guarda o fluxo em desenvolvimento, sem rodar")
                .disabled(flowDrafts.allSatisfy {
                    $0.agentID == nil
                        || $0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                })
                Button {
                    let steps: [(agentID: UUID, instruction: String,
                                 reserves: [UUID], pauta: [UUID],
                                 startHour: Int?, startMinute: Int?,
                                 dependsOnSteps: [Int])] = flowDrafts.enumerated().compactMap { index, draft in
                        guard let agentID = draft.agentID,
                              !draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        else { return nil }
                        let calendar = Calendar.current
                        return (agentID, draft.text,
                                Array(draft.reserves),
                                draft.pautaOn ? Array(draft.pauta) : [],
                                draft.scheduled
                                    ? calendar.component(.hour, from: draft.startTime) : nil,
                                draft.scheduled
                                    ? calendar.component(.minute, from: draft.startTime) : nil,
                                Array(flowDepends[index] ?? (index > 0 ? [index] : [])).sorted())
                    }
                    if flowRoutineOn {
                        let calendar = Calendar.current
                        let times = flowRoutineTimes.map {
                            FlowRoutine.DayTime(
                                hour: calendar.component(.hour, from: $0),
                                minute: calendar.component(.minute, from: $0))
                        }.sorted { $0.minutesOfDay < $1.minutesOfDay }
                        let routine = FlowRoutine(
                            id: editingFlowRoutineID ?? UUID(),
                            name: FlowRoutine.resolvedName(
                                flowNameDraft,
                                instructions: steps.map(\.instruction)),
                            nameIsAutomatic: flowNameDraft.trimmingCharacters(
                                in: .whitespacesAndNewlines).isEmpty,
                            steps: steps.map {
                                FlowRoutine.Step(agentID: $0.agentID,
                                                 instruction: $0.instruction,
                                                 reserves: $0.reserves,
                                                 pauta: $0.pauta,
                                                 startHour: $0.startHour,
                                                 startMinute: $0.startMinute,
                                                 dependsOnSteps: $0.dependsOnSteps)
                            },
                            hour: times.first?.hour ?? 9,
                            minute: times.first?.minute ?? 0,
                            weekdays: flowRoutineEveryDay
                                ? [] : Array(flowRoutineWeekdays).sorted(),
                            timesPerDay: times)
                        if editingFlowRoutineID != nil {
                            store.updateFlowRoutine(routine)
                        } else {
                            store.saveFlowRoutine(routine)
                        }
                        resetFlowRoutineForm()
                    } else {
                        store.createFlow(steps: steps, origin: "montado pelo Diretor", name: flowNameDraft)
                    }
                    showingFlowForm = false
                    showingFlows = true
                    flowNameDraft = ""
                    flowDrafts = [(nil, "", [], false, [], false, Date()), (nil, "", [], false, [], false, Date())]
                } label: {
                    Text(flowRoutineOn
                         ? (editingFlowRoutineID == nil
                            ? "Salvar rotina" : "Salvar programação")
                         : "Iniciar fluxo")
                        .font(.system(size: 12, weight: .bold))
                        .padding(.horizontal, 14).padding(.vertical, 7)
                        .background(Theme.accent, in: RoundedRectangle(cornerRadius: 8))
                        .foregroundStyle(.black)
                }
                .buttonStyle(.plain)
                .disabled(flowDrafts.contains { draft in
                    guard let id = draft.agentID else { return false }
                    return !store.actors.contains { $0.id == id }
                }
                    || flowDrafts.filter {
                    $0.agentID != nil
                        && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                }.count < 2
                    || (flowRoutineOn && !flowRoutineEveryDay
                        && flowRoutineWeekdays.isEmpty))
            }
        }
        .padding(14)
        .frame(width: 540)
        .frame(maxHeight: .infinity)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.line, lineWidth: 1))
        .shadow(color: .black.opacity(0.35), radius: 18, y: 6)
        .padding(12)
        .transition(.opacity)
    }

    /// Painel geral de tarefas: log de todos os agentes, filtrável.
    @ViewBuilder
    private var tasksPanel: some View {
        if store.tasksPanelVisible {
            let all: [(agent: Agent, task: AgentTask)] = store.actors.flatMap { actor in
                actor.agent.tasks.map { (agent: actor.agent, task: $0) }
            }.sorted { $0.task.createdAt > $1.task.createdAt }
            let filtered = all.filter { entry in
                switch taskFilter {
                case "Pendentes": return entry.task.status == .pending
                case "Em processo": return entry.task.status == .running
                case "Concluídas":
                    return entry.task.status == .done
                case "Erros":
                    return entry.task.status == .failed
                default: return true
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "checklist").foregroundStyle(Theme.accent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Tarefas").font(.system(size: 15, weight: .bold, design: .rounded))
                        Text("Log geral de todos os agentes").font(.system(size: 11)).foregroundStyle(Theme.muted)
                    }
                    Spacer()
                    Button { editingFlowRoutineID = nil; flowNameDraft = ""; showingFlowForm = true } label: {
                        Label("Novo fluxo", systemImage: "arrow.triangle.branch")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.accent)
                    .help("Linha de produção: etapas em cadeia, cada uma só começa quando a anterior concluir")
                    Button { store.tasksPanelVisible = false } label: {
                        Image(systemName: "xmark.circle.fill").font(.system(size: 17)).foregroundStyle(Theme.muted)
                    }
                    .buttonStyle(.plain)
                }
                VStack(spacing: 6) {
                    HStack(spacing: 6) {
                        ForEach(["Todas", "Pendentes", "Em processo"], id: \.self) { filter in
                            taskFilterButton(filter)
                        }
                    }
                    HStack(spacing: 6) {
                        ForEach(["Concluídas", "Erros"], id: \.self) { filter in
                            taskFilterButton(filter)
                        }
                    }
                }
                Divider().overlay(Theme.line)
                ThinScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        if filtered.isEmpty {
                            Text("Nenhuma tarefa neste filtro.")
                                .font(.system(size: 12)).foregroundStyle(Theme.muted)
                        }
                        ForEach(filtered, id: \.task.id) { entry in
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 5) {
                                    Circle().fill(taskColor(entry.task.status)).frame(width: 6, height: 6)
                                    Text(entry.agent.name)
                                        .font(.system(size: 12, weight: .bold))
                                        .foregroundStyle(Color(hex: entry.agent.identityColor.hex))
                                        .lineLimit(1).fixedSize()
                                    Text(taskAgentSubtitle(entry.agent))
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(Theme.muted)
                                        .lineLimit(1).truncationMode(.tail)
                                    Spacer(minLength: 4)
                                    Text(entry.task.status.rawValue)
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundStyle(Theme.muted).fixedSize()
                                }
                                Text(entry.task.title)
                                    .font(.system(size: 12)).foregroundStyle(Theme.text)
                                    .lineLimit(1).truncationMode(.tail)
                                if let step = entry.task.flowStep, let total = entry.task.flowTotal {
                                    Text(entry.task.dependsOnTaskID != nil && entry.task.flowReleased != true
                                         ? "Fluxo · etapa \(step) de \(total) · aguardando \(entry.task.dependsOnLabel ?? "etapa anterior")"
                                         : "Fluxo · etapa \(step) de \(total)")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(Theme.accent).lineLimit(1)
                                }
                                if let link = ceoMissionLinkText(entry.task) {
                                    Text(link)
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(Theme.accent).lineLimit(1)
                                }
                                HStack(spacing: 10) {
                                    Text((entry.task.finishedAt ?? entry.task.createdAt)
                                            .formatted(date: .abbreviated, time: .shortened)
                                         + (entry.task.delegatedFrom.map { " · delegada de \($0)" } ?? ""))
                                        .font(.system(size: 10)).foregroundStyle(Theme.muted)
                                        .lineLimit(1).truncationMode(.tail)
                                    Spacer(minLength: 4)
                                    if entry.task.status == .running
                                        || entry.task.status == .pending {
                                        Button {
                                            store.interruptTask(agentID: entry.agent.id,
                                                                taskID: entry.task.id)
                                        } label: {
                                            Image(systemName: "stop.circle")
                                                .font(.system(size: 12, weight: .semibold))
                                        }
                                        .buttonStyle(.plain)
                                        .foregroundStyle(Color(hex: 0xE57C7C))
                                        .help("Interromper tarefa")
                                        .accessibilityLabel("Interromper tarefa")
                                    }
                                    if !entry.task.isCEOMissionParent,
                                       entry.task.status == .done || entry.task.status == .failed
                                        || entry.task.status == .denied || entry.task.status == .interrupted {
                                        Button {
                                            store.repeatTask(agentID: entry.agent.id,
                                                             taskID: entry.task.id)
                                        } label: {
                                            Image(systemName: "arrow.clockwise")
                                                .font(.system(size: 11, weight: .semibold))
                                        }
                                        .buttonStyle(.plain)
                                        .foregroundStyle(Theme.accent)
                                        .help("Refazer tarefa")
                                        .accessibilityLabel("Refazer tarefa")
                                    }
                                    Button {
                                        if taskDetailsTaskID == entry.task.id {
                                            taskDetailsAgentID = nil
                                            taskDetailsTaskID = nil
                                        }
                                        store.removeTask(agentID: entry.agent.id,
                                                         taskID: entry.task.id)
                                    } label: {
                                        Image(systemName: "trash")
                                            .font(.system(size: 11, weight: .semibold))
                                    }
                                    .buttonStyle(.plain)
                                    .foregroundStyle(Color(hex: 0xE57C7C))
                                    .help("Excluir tarefa")
                                    .accessibilityLabel("Excluir tarefa")
                                    Button {
                                        taskDetailsAgentID = entry.agent.id
                                        taskDetailsTaskID = entry.task.id
                                    } label: {
                                        Label("Detalhes", systemImage: "list.bullet.rectangle")
                                            .font(.system(size: 10, weight: .semibold))
                                    }
                                    .buttonStyle(.plain)
                                    .foregroundStyle(Theme.accent)
                                    .help("Detalhes da tarefa: log do que o agente está fazendo")
                                    .accessibilityLabel("Detalhes da tarefa")
                                }
                            }
                            .padding(.horizontal, 8).padding(.vertical, 6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Theme.panelLight, in: RoundedRectangle(cornerRadius: 8))
                            .contentShape(Rectangle())
                            .onTapGesture {
                                taskDetailsAgentID = entry.agent.id
                                taskDetailsTaskID = entry.task.id
                            }
                            .help("Abrir detalhes da tarefa")
                            .accessibilityLabel("Abrir detalhes da tarefa de \(entry.agent.name)")
                            .saturation(store.isAgentOffline(entry.agent.id) ? 0 : 1)
                            .opacity(store.isAgentOffline(entry.agent.id) ? 0.5 : 1)
                        }
                    }
                }
            }
            .padding(14)
            .frame(width: 370)
            .frame(maxHeight: .infinity)
            .background(Theme.panel.opacity(0.97), in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.line, lineWidth: 1))
            .shadow(color: .black.opacity(0.45), radius: 18, y: 8)
            .padding(12)
            .transition(.move(edge: .leading).combined(with: .opacity))
        }
    }


    /// Detalhes da tarefa: log etapa por etapa do que o agente
    /// está fazendo para executar, com hora, atualizando ao vivo
    /// enquanto executa e completo depois de concluir/errar.
    @ViewBuilder
    private var taskDetailsPanel: some View {
        if let agentID = taskDetailsAgentID, let taskID = taskDetailsTaskID,
           let actor = store.actors.first(where: { $0.id == agentID }),
           let task = actor.agent.tasks.first(where: { $0.id == taskID }) {
            let agent = actor.agent
            let color = Color(hex: agent.identityColor.hex)
            let entries = task.log ?? []
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "list.bullet.rectangle").foregroundStyle(color)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Detalhes da tarefa")
                            .font(.system(size: 15, weight: .bold, design: .rounded))
                        Text("\(agent.name) · \(task.status.rawValue)"
                             + (task.status == .running ? " · ao vivo" : ""))
                            .font(.system(size: 11)).foregroundStyle(color)
                    }
                    Spacer()
                    Button {
                        taskDetailsAgentID = nil
                        taskDetailsTaskID = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 17)).foregroundStyle(Theme.muted)
                    }
                    .buttonStyle(.plain)
                }
                Text(task.title)
                    .font(.system(size: 13, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
                if task.status == .done,
                   let note = task.substitutionNote
                       ?? OfficeStore.substitutionNote(result: task.result,
                                                      log: task.log) {
                    // Selo discreto: conclusão com troca/substituição
                    // em relação ao pedido, sem poluir a tela.
                    HStack(spacing: 5) {
                        Text("⚠").font(.system(size: 11))
                        Text(note).font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(Color(hex: 0xE8C97A))
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(Color(hex: 0xE8C97A).opacity(0.14), in: Capsule())
                    .help("Esta tarefa concluiu com uma troca/substituição em relação ao pedido. Veja a conclusão e o log.")
                }
                Text("Criada em \(task.createdAt.formatted(date: .abbreviated, time: .shortened))"
                     + (task.finishedAt.map {
                         " · terminou em \($0.formatted(date: .abbreviated, time: .shortened))"
                       } ?? "")
                     + (task.delegatedFrom.map { " · delegada de \($0)" } ?? ""))
                    .font(.system(size: 10)).foregroundStyle(Theme.muted)
                // Pedido/prompt inteiro em área pequena expansível:
                // pedido longo não polui; horário de entrada visível.
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text("PEDIDO · entrou às \(task.createdAt.formatted(date: .omitted, time: .standard))")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundStyle(color)
                        Spacer(minLength: 0)
                        Button {
                            expandedRequestTaskID =
                                expandedRequestTaskID == task.id ? nil : task.id
                        } label: {
                            Label(expandedRequestTaskID == task.id ? "Contrair" : "Expandir",
                                  systemImage: expandedRequestTaskID == task.id
                                      ? "chevron.up" : "chevron.down")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .buttonStyle(.plain).foregroundStyle(color)
                        .help("Mostrar/ocultar o pedido inteiro")
                    }
                    Text(task.instruction)
                        .font(.system(size: 11)).foregroundStyle(Theme.text)
                        .lineLimit(expandedRequestTaskID == task.id ? nil : 3)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.panelLight, in: RoundedRectangle(cornerRadius: 9))
                if let link = ceoMissionLinkText(task) {
                    Text(link)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(color)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Divider().overlay(Theme.line)
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            if entries.isEmpty {
                                Text("Esta tarefa é anterior ao registro detalhado. O log etapa por etapa passa a valer nas próximas execuções.")
                                    .font(.system(size: 11)).foregroundStyle(Theme.muted)
                                    .fixedSize(horizontal: false, vertical: true)
                                if !task.result.isEmpty {
                                    Text(task.result)
                                        .font(.system(size: 11)).foregroundStyle(Theme.text)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            ForEach(entries) { entry in
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Text(entry.at.formatted(date: .omitted, time: .standard))
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundStyle(color)
                                    Circle().fill(color).frame(width: 6, height: 6)
                                    Text(entry.text)
                                        .font(.system(size: 11)).foregroundStyle(Theme.text)
                                        .fixedSize(horizontal: false, vertical: true)
                                    Spacer(minLength: 0)
                                }
                                .id(entry.id)
                            }
                            if !task.result.isEmpty {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 6) {
                                        Text("CONCLUSÃO")
                                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                                            .foregroundStyle(color)
                                        Spacer(minLength: 0)
                                        Button {
                                            NSPasteboard.general.clearContents()
                                            NSPasteboard.general.setString(task.result, forType: .string)
                                            copiedConclusionID = task.id
                                        } label: {
                                            Image(systemName: copiedConclusionID == task.id ? "checkmark" : "doc.on.doc")
                                                .font(.system(size: 11, weight: .semibold))
                                        }
                                        .buttonStyle(.plain)
                                        .foregroundStyle(color)
                                        .help(copiedConclusionID == task.id ? "Conclusão copiada" : "Copiar conclusão")
                                        .accessibilityLabel("Copiar conclusão")
                                    }
                                    Text(task.result)
                                        .font(.system(size: 11)).foregroundStyle(Theme.text)
                                        .fixedSize(horizontal: false, vertical: true)
                                        .textSelection(.enabled)
                                }
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Theme.panelLight, in: RoundedRectangle(cornerRadius: 9))
                            }
                            Color.clear.frame(height: 1).id("taskLogBottom")
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(ThinScrollerInstaller())
                    }
                    .onChange(of: entries.count) { _, _ in
                        withAnimation(.easeOut(duration: 0.2)) {
                            proxy.scrollTo("taskLogBottom", anchor: .bottom)
                        }
                    }
                    .onAppear {
                        proxy.scrollTo("taskLogBottom", anchor: .bottom)
                    }
                }
            }
            .padding(14)
            .frame(width: 400)
            .frame(maxHeight: .infinity)
            .background(Theme.panel.opacity(0.97), in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(color.opacity(0.55), lineWidth: 1))
            .shadow(color: .black.opacity(0.45), radius: 18, y: 8)
            .padding(12)
            .transition(.move(edge: .leading).combined(with: .opacity))
        }
    }

    private func verdictColor(_ verdict: FiscalVerdict) -> Color {
        switch verdict {
        case .onTrack: return Color(hex: 0x7CD6BD)
        case .late: return Color(hex: 0xE5B676)
        case .offline, .noModel: return Color(hex: 0xE57C7C)
        case .quotaRest: return Color(hex: 0xE8C97A)
        }
    }

    /// Painel do agente de TI (sistema): verificar APIs e Skills.
    @ViewBuilder
    private var tiPanel: some View {
        if store.tiPanelVisible {
            let round = store.tiRounds.first { $0.id == selectedTIRoundID }
                ?? store.tiRounds.first
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "server.rack").foregroundStyle(Color(hex: 0x57C6B2))
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text("Sala de TI").font(.system(size: 15, weight: .bold, design: .rounded))
                            Text("SISTEMA").font(.system(size: 9, weight: .bold, design: .monospaced))
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(Color(hex: 0x57C6B2).opacity(0.25), in: Capsule())
                                .foregroundStyle(Color(hex: 0x57C6B2))
                        }
                        Text(store.tiRunning ? "Verificando…" : store.tiScheduleLabel)
                            .font(.system(size: 11)).foregroundStyle(Theme.muted)
                    }
                    Spacer()
                    Button { store.tiPanelVisible = false } label: {
                        Image(systemName: "xmark.circle.fill").font(.system(size: 17)).foregroundStyle(Theme.muted)
                    }
                    .buttonStyle(.plain)
                }
                Text("O agente de TI verifica se as APIs e Skills estão funcionando: testa as APIs de verdade e confere skills ativas, instruções e vínculos.")
                    .font(.system(size: 11)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                detail("TI", "Rotina do sistema, sem IA — testa APIs e Skills")
                if let last = store.tiConfig.lastRoundAt {
                    detail("Última verificação", last.formatted(date: .abbreviated, time: .shortened))
                }
                HStack(spacing: 8) {
                    Button {
                        selectedTIRoundID = nil
                        store.verifyTINow()
                    } label: {
                        Label(store.tiRunning ? "Verificando…" : "Verificar agora",
                              systemImage: "stethoscope")
                    }
                    .buttonStyle(ChromeButton(primary: true))
                    .disabled(store.tiRunning)
                    Button { showingTIEditor = true } label: {
                        Label("Configurar", systemImage: "gearshape.fill")
                    }
                    .buttonStyle(ChromeButton())
                }
                Divider().overlay(Theme.line)
                ThinScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        if let round {
                            HStack(spacing: 6) {
                                Text(round.date.formatted(date: .abbreviated, time: .shortened))
                                    .font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.accent)
                                Spacer(minLength: 0)
                                Text(round.usedLLM ? "Resumo do LLM" : "Relatório factual")
                                    .font(.system(size: 10, design: .monospaced)).foregroundStyle(Theme.muted)
                            }
                            Text(round.summary)
                                .font(.system(size: 12, weight: .semibold))
                                .fixedSize(horizontal: false, vertical: true)
                            ForEach(round.items) { item in
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 7) {
                                        Circle().fill(tiVerdictColor(item.verdict))
                                            .frame(width: 8, height: 8)
                                        Text("\(item.kind) · \(item.name)")
                                            .font(.system(size: 12, weight: .semibold))
                                        Spacer(minLength: 0)
                                        Text(item.verdict.rawValue)
                                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                                            .padding(.horizontal, 7).padding(.vertical, 3)
                                            .background(tiVerdictColor(item.verdict).opacity(0.22), in: Capsule())
                                    }
                                    Text(item.detail)
                                        .font(.system(size: 11)).foregroundStyle(Theme.muted)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                .padding(8)
                                .background(Theme.panelLight, in: RoundedRectangle(cornerRadius: 8))
                            }
                            Text(cleanReportText(round.report))
                                .font(.system(size: 12))
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)
                        } else {
                            Text("Nenhuma verificação ainda. Toque em Verificar agora: as APIs ativas são testadas de verdade e as skills são conferidas.")
                                .font(.system(size: 12)).foregroundStyle(Theme.muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if store.tiRounds.count > 1 {
                            Divider().overlay(Theme.line)
                            Text("VERIFICAÇÕES ANTERIORES")
                                .font(.system(size: 10, weight: .bold, design: .monospaced))
                                .foregroundStyle(Theme.muted)
                            ForEach(store.tiRounds) { past in
                                Button { selectedTIRoundID = past.id } label: {
                                    HStack {
                                        Text(past.date.formatted(date: .abbreviated, time: .shortened))
                                            .font(.system(size: 12))
                                        Spacer()
                                        Text(past.summary).font(.system(size: 11))
                                            .foregroundStyle(Theme.muted).lineLimit(1)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .padding(14)
            .frame(width: 370)
            .frame(maxHeight: .infinity)
            .background(Theme.panel.opacity(0.97), in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color(hex: 0x57C6B2).opacity(0.45), lineWidth: 1))
            .shadow(color: .black.opacity(0.45), radius: 18, y: 8)
            .padding(12)
            .transition(.move(edge: .leading).combined(with: .opacity))
        }
    }

    private func tiVerdictColor(_ verdict: TICheckVerdict) -> Color {
        switch verdict {
        case .working: return Color(hex: 0x7CD6BD)
        case .failed: return Color(hex: 0xE57C7C)
        case .noKey: return Color(hex: 0xE5B676)
        case .disabled: return Theme.muted
        }
    }

    /// Central de notificações do escritório + configuração de mensagens.
    @ViewBuilder

    private var settingsPanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Configurações").font(.system(size: 16, weight: .bold, design: .rounded)).foregroundStyle(Theme.text)
                Spacer()
                Button { showingSettings = false } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 18)).foregroundStyle(Theme.muted) }.buttonStyle(.plain)
            }
            .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 10)
        ScrollView {
        VStack(alignment: .leading, spacing: 12) {
            Text("Atualizações automáticas").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.text)
            Text("Projeto em GitHub privado. Verificação 2x ao dia; com automático ligado, baixa e prepara em segundo plano sem fechar. Aplicar exige relançamento rápido do app no macOS — estado, tarefas e fluxo são preservados pela continuidade ao reabrir.")
                .font(.system(size: 11)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            TextField("Repositório privado (dono/repositorio)", text: $updateRepo).textFieldStyle(.roundedBorder)
            HStack(spacing: 6) {
                Image(systemName: updateTokenSaved ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                    .foregroundStyle(updateTokenSaved ? Color.green : Color.orange)
                Text(updateTokenSaved ? "Token salvo no cofre" : "Nenhum token salvo ainda")
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.text)
                if !updateTokenCheck.isEmpty {
                    Text("· \(updateTokenCheck)").font(.system(size: 11)).foregroundStyle(Theme.muted)
                }
                Spacer()
            }
            SecureField(KeychainStore.hasUsableKey(for: Self.githubTokenID) ? "Token do GitHub guardado no cofre — cole para trocar" : "Token do GitHub para atualizações", text: $updateTokenDraft).textFieldStyle(.roundedBorder)
            Text("O token não é nativo nem fica no código: você digita aqui e ele vai só para o cofre do app. Quem não tem token não baixa do repositório privado.")
                .font(.system(size: 11)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            Toggle("Atualizações automáticas", isOn: $updateAuto)
            HStack {
                Button("Salvar token no cofre") {
                    let clean = updateTokenDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !clean.isEmpty {
                        KeychainStore.save(clean, for: Self.githubTokenID)
                        updateTokenDraft = ""
                        updateTokenSaved = KeychainStore.hasUsableKey(for: Self.githubTokenID)
                        updateStatus = updateTokenSaved ? "Token salvo no cofre. Testando acesso ao repositório…" : "Não consegui guardar o token no cofre."
                        Task { await checkForUpdate(force: true) }
                    } else { updateStatus = "Cole o token antes de salvar." }
                }.buttonStyle(ChromeButton(primary: true))
                Button("Verificar agora") { Task { await checkForUpdate(force: true) } }.buttonStyle(ChromeButton())
                if !updateReadyPath.isEmpty {
                    Button("Aplicar e relançar") { applyPreparedUpdate() }.buttonStyle(ChromeButton(primary: true))
                }
            }
            if !updateStatus.isEmpty {
                Text(updateStatus).font(.system(size: 11)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }

            Divider()
            HStack(spacing: 6) {
                Text("Remoto — Empresa Remota").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.text)
                Button { showingRemoteInfo.toggle() } label: { Image(systemName: "info.circle").foregroundStyle(Theme.muted) }.buttonStyle(.plain)
                Spacer()
            }
            Text(remoteActive ? "✓ Ativo remotamente." : "Assista esta empresa de outro computador. Opcional e gratuito (sua conta Cloudflare).")
                .font(.system(size: 11)).foregroundStyle(remoteActive ? Color.green : Theme.muted).fixedSize(horizontal: false, vertical: true)
            if showingRemoteInfo {
                VStack(alignment: .leading, spacing: 4) {
                    Text("1. Toque em Criar conta Cloudflare grátis e cadastre-se.")
                    Text("2. Toque em Criar token de API.")
                    Text("3. Na Cloudflare, clique em Edit Cloudflare Workers.")
                    Text("4. Em Specific zone, troque para All zones (ou apague a política de zona).")
                    Text("5. Crie o token e copie na hora.")
                    Text("6. Cole o token aqui e salve no cofre.")
                    Text("7. Toque em Publicar relay. Pronto.")
                }.font(.system(size: 11)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button("Criar conta Cloudflare grátis") { NSWorkspace.shared.open(URL(string: "https://dash.cloudflare.com/sign-up")!) }.buttonStyle(ChromeButton())
                Button("Criar token de API") { NSWorkspace.shared.open(URL(string: "https://dash.cloudflare.com/profile/api-tokens")!) }.buttonStyle(ChromeButton())
            }
            HStack(spacing: 6) {
                Image(systemName: cfTokenSaved ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                    .foregroundStyle(cfTokenSaved ? Color.green : Color.orange)
                Text(cfTokenSaved ? "Token Cloudflare salvo no cofre" : "Nenhum token Cloudflare salvo ainda")
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.text)
                Spacer()
            }
            SecureField("Token de API da Cloudflare (não é sua senha)", text: $cfTokenDraft).textFieldStyle(.roundedBorder)
            HStack {
                Button("Salvar token no cofre") {
                    let clean = cfTokenDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                    if clean.isEmpty { cfStatus = "Cole o token antes de salvar." }
                    else {
                        KeychainStore.save(clean, for: Self.cloudflareTokenID)
                        cfTokenDraft = ""
                        cfTokenSaved = KeychainStore.hasUsableKey(for: Self.cloudflareTokenID)
                        cfStatus = cfTokenSaved ? "Token salvo no cofre. Agora toque em Publicar relay." : "Não consegui guardar o token no cofre."
                    }
                }.buttonStyle(ChromeButton())
                Button(publishingRelay ? "Publicando…" : "Publicar relay") { Task { await publishRelay() } }.buttonStyle(ChromeButton(primary: true)).disabled(publishingRelay)
            }
            if publishingRelay {
                HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Publicando relay na sua conta Cloudflare…").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.text) }
            } else if remoteActive && !remoteRelayURL.isEmpty {
                Text("✓ Relay publicado: \(remoteRelayURL)").font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.green).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            } else {
                Text("Relay ainda não publicado.").font(.system(size: 11)).foregroundStyle(Theme.muted)
            }
            if !cfStatus.isEmpty {
                Text(cfStatus).font(.system(size: 11, weight: .semibold)).foregroundStyle(cfStatus.hasPrefix("✓") ? Color.green : Theme.text).fixedSize(horizontal: false, vertical: true)
            }
            Text("Código de pareamento atual").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.text)
            HStack(spacing: 8) {
                Text(remotePairingCode.isEmpty ? "— nenhum código ainda —" : remotePairingCode)
                    .font(.system(size: 13, weight: .semibold, design: .monospaced)).foregroundStyle(Theme.text).textSelection(.enabled)
                Spacer()
                Button(pairingCopied ? "Copiado ✓" : "Copiar") {
                    NSPasteboard.general.clearContents(); NSPasteboard.general.setString(remotePairingCode, forType: .string); pairingCopied = true
                }.buttonStyle(ChromeButton()).disabled(remotePairingCode.isEmpty)
                Button("Gerar outro") { remotePairingCode = String(UUID().uuidString.prefix(12)).lowercased(); pairingCopied = false }.buttonStyle(ChromeButton())
            }
            .padding(10).background(Theme.panel.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
            Text("Este código fica salvo aqui e só muda ao gerar outro (o antigo é revogado). Quem assiste usa ele + o nome de usuário dele.")
                .font(.system(size: 11)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16).padding(.trailing, 14).padding(.bottom, 16)
        }
        }
        .frame(width: 460).frame(maxHeight: .infinity, alignment: .top)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.line, lineWidth: 1))
        .padding(12)
        .transition(.move(edge: .leading).combined(with: .opacity))
    }


    /// Publica o relay na conta Cloudflare do próprio usuário via API
    /// oficial, usando o token guardado no cofre. Sem senha, nunca.
    private func publishRelay() async {
        guard let token = KeychainStore.load(for: Self.cloudflareTokenID), !token.isEmpty else {
            cfStatus = "Salve o token de API da Cloudflare no cofre antes de publicar."; return
        }
        publishingRelay = true
        defer { publishingRelay = false }
        cfStatus = "Publicando relay na sua conta Cloudflare…"
        func call(_ method: String, _ path: String, body: Data? = nil, type: String = "application/json") async -> (Int, [String: Any]) {
            var req = URLRequest(url: URL(string: "https://api.cloudflare.com/client/v4" + path)!)
            req.httpMethod = method
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            req.setValue(type, forHTTPHeaderField: "Content-Type")
            req.httpBody = body
            do {
                let (data, resp) = try await URLSession.shared.data(for: req)
                let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
                return ((resp as? HTTPURLResponse)?.statusCode ?? 0, obj)
            } catch { return (0, ["error": error.localizedDescription]) }
        }
        let (ac, accounts) = await call("GET", "/accounts")
        guard ac == 200, let list = accounts["result"] as? [[String: Any]],
              let accountID = list.first?["id"] as? String else {
            cfStatus = "Token recusado ou sem conta acessível. Confira o token (Workers Scripts: Edit) e tente de novo."; return
        }
        let metadata: [String: Any] = [
            "main_module": "worker.js",
            "compatibility_date": "2026-01-01",
            "bindings": [["type": "durable_object_namespace", "name": "COMPANY_ROOM", "class_name": "CompanyRoom"]],
            "migrations": ["new_tag": "v1", "new_sqlite_classes": ["CompanyRoom"]]
        ]
        let boundary = "oa-\(UUID().uuidString)"
        var body = Data()
        func part(_ name: String, _ filename: String?, _ type: String, _ content: Data) {
            body.append("--\(boundary)\r\n".data(using: .utf8)!)
            body.append("Content-Disposition: form-data; name=\"\(name)\"\(filename.map { "; filename=\"\($0)\"" } ?? "")\r\n".data(using: .utf8)!)
            body.append("Content-Type: \(type)\r\n\r\n".data(using: .utf8)!)
            body.append(content); body.append("\r\n".data(using: .utf8)!)
        }
        part("metadata", nil, "application/json", (try? JSONSerialization.data(withJSONObject: metadata)) ?? Data())
        part("worker.js", "worker.js", "application/javascript+module", Self.relayWorkerJS.data(using: .utf8)!)
        body.append("--\(boundary)--\r\n".data(using: .utf8)!)
        let (pc, pub) = await call("PUT", "/accounts/\(accountID)/workers/scripts/officeagents-relay",
                                   body: body, type: "multipart/form-data; boundary=\(boundary)")
        guard pc == 200, (pub["success"] as? Bool) == true else {
            let errs = (pub["errors"] as? [[String: Any]])?.first?["message"] as? String ?? "erro \(pc)"
            cfStatus = "Cloudflare recusou publicar: \(errs). Confira a permissão Workers Scripts: Edit do token."; return
        }
        _ = await call("PUT", "/accounts/\(accountID)/workers/scripts/officeagents-relay/subdomain",
                       body: "{\"enabled\":true}".data(using: .utf8))
        let (sc, sub) = await call("GET", "/accounts/\(accountID)/workers/subdomain")
        let name = ((sub["result"] as? [String: Any])?["subdomain"] as? String) ?? ""
        guard sc == 200, !name.isEmpty else {
            cfStatus = "Relay publicado, mas não li o subdomínio da conta. Cole o endereço workers.dev na tela Empresa remota."; return
        }
        remoteRelayURL = "https://officeagents-relay.\(name).workers.dev"
        if remotePairingCode.isEmpty { remotePairingCode = String(UUID().uuidString.prefix(12)).lowercased() }
        remoteActive = true
        cfStatus = "✓ Relay publicado e ativo remotamente: \(remoteRelayURL). Código de pareamento pronto; conecte pelo menu Empresa remota."
    }
    private static let relayWorkerJS = #"""
// OfficeAgents — relay da Empresa Remota (Cloudflare Workers Free)
// Uma sala por empresa (Durable Object SQLite + WebSocket Hibernation).
// Host publica snapshot só quando muda; viewers assistem; presença pelo nome.
export class CompanyRoom {
  constructor(state) { this.state = state; }
  async fetch(req) {
    if (req.headers.get("Upgrade") !== "websocket") return new Response("ws only", {status:426});
    const url = new URL(req.url);
    const role = url.searchParams.get("role") || "viewer";
    const name = (url.searchParams.get("name") || "").slice(0,60);
    if (!name) return new Response("nome obrigatorio", {status:400});
    const pair = new WebSocketPair();
    this.state.acceptWebSocket(pair[1], [role]);
    pair[1].serializeAttachment({role, name});
    const snap = await this.state.storage.get("snapshot");
    if (snap && role === "viewer") pair[1].send(JSON.stringify({type:"snapshot", data:snap}));
    this.broadcastPresence();
    return new Response(null, {status:101, webSocket: pair[0]});
  }
  viewers() {
    return this.state.getWebSockets("viewer").map(ws => {
      try { return ws.deserializeAttachment()?.name; } catch { return null; }
    }).filter(Boolean);
  }
  broadcastPresence() {
    const msg = JSON.stringify({type:"presence", viewers:this.viewers()});
    for (const ws of this.state.getWebSockets()) { try { ws.send(msg); } catch {} }
  }
  async webSocketMessage(ws, message) {
    const att = ws.deserializeAttachment() || {};
    if (att.role !== "host") return; // viewer só assiste (etapa 4 depois)
    let obj; try { obj = JSON.parse(message); } catch { return; }
    if (obj.type === "snapshot") {
      await this.state.storage.put("snapshot", obj.data);
      const msg = JSON.stringify({type:"snapshot", data:obj.data});
      for (const v of this.state.getWebSockets("viewer")) { try { v.send(msg); } catch {} }
    }
  }
  async webSocketClose() { this.broadcastPresence(); }
  async webSocketError() { this.broadcastPresence(); }
}
export default {
  async fetch(req, env) {
    const url = new URL(req.url);
    const room = url.searchParams.get("room") || "";
    if (!/^[A-Za-z0-9-]{8,64}$/.test(room)) return new Response("room invalida", {status:400});
    const id = env.COMPANY_ROOM.idFromName(room);
    return env.COMPANY_ROOM.get(id).fetch(req);
  }
};
"""#

    private func checkForUpdate(force: Bool) async {
        if !force && Date().timeIntervalSince1970 - updateLastCheck < 12 * 3600 { return }
        let repo = updateRepo.trimmingCharacters(in: .whitespaces)
        guard repo.contains("/"), let token = KeychainStore.load(for: Self.githubTokenID), !token.isEmpty else {
            if force { updateStatus = "Informe o repositório privado (dono/repositorio) e salve o token no cofre." }
            return
        }
        updateLastCheck = Date().timeIntervalSince1970
        setUpdatePhase("verificando…")
        var req = URLRequest(url: URL(string: "https://api.github.com/repos/\(repo)/releases/latest")!)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard (resp as? HTTPURLResponse)?.statusCode == 200,
                  let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let tag = obj["tag_name"] as? String else {
                setUpdatePhase(""); updateTokenCheck = "token recusado ou sem release"; updateStatus = "GitHub não respondeu com uma release (confira repositório e token)."; return
            }
            let current = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
            func nums(_ s: String) -> [Int] { s.split { !$0.isNumber }.map { Int($0) ?? 0 } }
            guard nums(tag).lexicographicallyPrecedes(nums(current)) == false, nums(tag) != nums(current) else {
                setUpdatePhase("")
                updateTokenCheck = "acesso ao GitHub OK"; updateStatus = "Token funcionando. Você já está na versão mais recente (\(current))."; return
            }
            let assets = obj["assets"] as? [[String: Any]] ?? []
            guard let asset = assets.first(where: { ($0["name"] as? String ?? "").hasSuffix(".zip") }),
                  let assetURL = asset["url"] as? String, let url = URL(string: assetURL) else {
                setUpdatePhase(""); updateStatus = "Release \(tag) sem arquivo .zip do app."; return
            }
            updateStatus = "Atualização \(tag) encontrada."
            if updateAuto || force { await downloadUpdate(url: url, token: token, tag: tag) }
        } catch { setUpdatePhase(""); updateStatus = "Falha ao verificar: \(error.localizedDescription)" }
    }

    private func downloadUpdate(url: URL, token: String, tag: String) async {
        var req = URLRequest(url: url)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/octet-stream", forHTTPHeaderField: "Accept")
        do {
            setUpdatePhase("baixando \(tag)…")
            updateStatus = "Baixando \(tag) em segundo plano, sem fechar o sistema…"
            let (tmp, resp) = try await URLSession.shared.download(for: req)
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else { setUpdatePhase(""); updateStatus = "Download recusado pelo GitHub."; return }
            let fm = FileManager.default
            let dir = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/OfficeAgents/Updates/\(tag)")
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let zip = dir.appendingPathComponent("OfficeAgents.zip")
            try? fm.removeItem(at: zip); try fm.moveItem(at: tmp, to: zip)
            let unzip = Process(); unzip.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            unzip.arguments = ["-x", "-k", zip.path, dir.path]
            try unzip.run(); unzip.waitUntilExit()
            let app = dir.appendingPathComponent("OfficeAgents.app")
            guard fm.fileExists(atPath: app.path) else { updateStatus = "Zip baixado sem OfficeAgents.app dentro."; return }
            updateReadyPath = app.path
            setUpdatePhase("pronta para aplicar")
            updateStatus = "Atualização \(tag) baixada e preparada. Aplicar relança o app rapidamente, preservando o estado."
        } catch { setUpdatePhase(""); updateStatus = "Falha no download: \(error.localizedDescription)" }
    }

    private func applyPreparedUpdate() {
        setUpdatePhase("aplicando e relançando…")
        updateStatus = "Aplicando atualização e relançando…"
        let dest = Bundle.main.bundleURL.path
        let script = """
        #!/bin/zsh
        while kill -0 \(ProcessInfo.processInfo.processIdentifier) 2>/dev/null; do sleep 0.2; done
        rm -rf "\(dest).old"; mv "\(dest)" "\(dest).old"
        ditto "\(updateReadyPath)" "\(dest)" && open "\(dest)"
        HB="$HOME/Library/Application Support/OfficeAgents/heartbeat"
        START=$(date +%s); OK=0
        while [ $(( $(date +%s) - START )) -lt 120 ]; do
          NOW=$(date +%s); STAMP=$(cat "$HB" 2>/dev/null | cut -d. -f1)
          if [ -n "$STAMP" ] && [ $(( NOW - STAMP )) -lt 20 ] && [ "$STAMP" -gt "$START" ]; then OK=1; break; fi
          sleep 5
        done
        if [ "$OK" = "1" ]; then rm -rf "\(dest).old"; else
          pkill -f "\(dest)/Contents/MacOS/" ; sleep 2
          rm -rf "\(dest)"; mv "\(dest).old" "\(dest)"; open "\(dest)"
        fi
        """
        let path = NSTemporaryDirectory() + "officeagents-update.sh"
        try? script.write(toFile: path, atomically: true, encoding: .utf8)
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/zsh"); p.arguments = [path]
        try? p.run()
        NSApp.terminate(nil)
    }

    @ViewBuilder
    private var notificationsPanel: some View {
        if store.notificationsPanelVisible {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "bell.fill").foregroundStyle(Theme.accent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Notificações").font(.system(size: 15, weight: .bold, design: .rounded))
                        Text(store.unreadNotificationCount > 0
                             ? "\(store.unreadNotificationCount) não lida(s)"
                             : "Tudo lido")
                            .font(.system(size: 11)).foregroundStyle(Theme.muted)
                    }
                    Spacer()
                    Button { showingNotificationSettings.toggle() } label: {
                        Image(systemName: "gearshape.fill").font(.system(size: 15))
                            .foregroundStyle(showingNotificationSettings ? Theme.accent : Theme.muted)
                    }
                    .buttonStyle(.plain)
                    .help("Configurar notificações")
                    .accessibilityLabel("Configurar notificações")
                    Button { store.notificationsPanelVisible = false } label: {
                        Image(systemName: "xmark.circle.fill").font(.system(size: 17)).foregroundStyle(Theme.muted)
                    }
                    .buttonStyle(.plain)
                }
                if !showingNotificationSettings {
                HStack(spacing: 8) {
                    Button("Marcar todas como lidas") { store.markAllNotificationsRead() }
                        .buttonStyle(ChromeButton())
                        .disabled(store.unreadNotificationCount == 0)
                    Button("Limpar") { store.clearNotifications() }
                        .buttonStyle(ChromeButton())
                        .disabled(store.officeNotifications.isEmpty)
                }
                }
                Divider().overlay(Theme.line)
                ThinScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        if !showingNotificationSettings {
                        if store.officeNotifications.isEmpty {
                            Text("Nenhuma notificação. API que parar, modelo que sair do ar e não voltar, tarefa, pauta e imagem gerada aparecem aqui, conforme a configuração na engrenagem acima.")
                                .font(.system(size: 12)).foregroundStyle(Theme.muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        ForEach(store.officeNotifications) { item in
                            Button { store.markNotificationRead(item.id) } label: {
                                HStack(alignment: .top, spacing: 9) {
                                    Image(systemName: item.kind.icon)
                                        .foregroundStyle(item.isRead ? Theme.muted : Theme.accent)
                                        .frame(width: 18)
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 6) {
                                            Text(item.title)
                                                .font(.system(size: 12, weight: item.isRead ? .medium : .bold))
                                                .foregroundStyle(Theme.text)
                                                .multilineTextAlignment(.leading)
                                            if !item.isRead {
                                                Circle().fill(Theme.accent).frame(width: 7, height: 7)
                                            }
                                        }
                                        Text(item.body)
                                            .font(.system(size: 11)).foregroundStyle(Theme.muted)
                                            .multilineTextAlignment(.leading)
                                            .fixedSize(horizontal: false, vertical: true)
                                        Text(item.date.formatted(date: .abbreviated, time: .shortened))
                                            .font(.system(size: 10, design: .monospaced))
                                            .foregroundStyle(Theme.muted)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .padding(9)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Theme.panelLight, in: RoundedRectangle(cornerRadius: 9))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                        }
                        if showingNotificationSettings {
                        Text("CONFIGURAÇÃO DE MENSAGENS")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundStyle(Theme.muted)
                        Text("Onde ver")
                            .font(.system(size: 12, weight: .semibold))
                        Picker("Onde ver", selection: Binding(
                            get: { store.notificationSettings.delivery },
                            set: { value in
                                var settings = store.notificationSettings
                                settings.delivery = value
                                store.updateNotificationSettings(settings)
                            })) {
                            ForEach(NotificationDelivery.allCases) { delivery in
                                Text(delivery.rawValue).tag(delivery)
                            }
                        }
                        .labelsHidden().pickerStyle(.segmented)
                        Text("O que ver")
                            .font(.system(size: 12, weight: .semibold))
                        ForEach(OfficeNotificationKind.allCases) { kind in
                            Toggle(isOn: Binding(
                                get: { !store.notificationSettings.disabledKinds.contains(kind.rawValue) },
                                set: { on in
                                    var settings = store.notificationSettings
                                    if on {
                                        settings.disabledKinds.removeAll { $0 == kind.rawValue }
                                    } else if !settings.disabledKinds.contains(kind.rawValue) {
                                        settings.disabledKinds.append(kind.rawValue)
                                    }
                                    store.updateNotificationSettings(settings)
                                })) {
                                Label(kind.rawValue, systemImage: kind.icon)
                                    .font(.system(size: 12))
                            }
                            .toggleStyle(.checkbox)
                        }
                        }
                    }
                }
            }
            .padding(14)
            .frame(width: 370)
            .frame(maxHeight: .infinity)
            .background(Theme.panel.opacity(0.97), in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.line, lineWidth: 1))
            .shadow(color: .black.opacity(0.45), radius: 18, y: 8)
            .padding(12)
            .transition(.move(edge: .leading).combined(with: .opacity))
        }
    }

    private var tiPermissionCard: some View {
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 14) {
                Label("TI verificar APIs e Skills?", systemImage: "server.rack")
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                Text("O TI, rotina do sistema sem IA, vai testar as APIs ativas e conferir as skills. Nenhum token é gasto.")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    Button("Negar") { store.resolveTIPermission(allow: false, always: false) }
                        .buttonStyle(ChromeButton())
                    Spacer()
                    Button("Permitir para sempre") { store.resolveTIPermission(allow: true, always: true) }
                        .buttonStyle(ChromeButton())
                    Button("Permitir") { store.resolveTIPermission(allow: true, always: false) }
                        .buttonStyle(ChromeButton(primary: true))
                        .keyboardShortcut(.defaultAction)
                }
            }
            .padding(22)
            .frame(width: 460)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(Theme.line, lineWidth: 1))
            .shadow(color: .black.opacity(0.4), radius: 24, y: 10)
        }
    }

    private var fiscalPermissionCard: some View {
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 14) {
                Label("Fiscal fazer a ronda?", systemImage: "checkmark.shield.fill")
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                Text("O Fiscal vai visitar todos os agentes e redigir o relatório com o modelo dele (\(store.fiscalConfig.modelLabel)). É uma chamada ao modelo por ronda.")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    Button("Negar") { store.resolveFiscalPermission(allow: false, always: false) }
                        .buttonStyle(ChromeButton())
                    Spacer()
                    Button("Permitir para sempre") { store.resolveFiscalPermission(allow: true, always: true) }
                        .buttonStyle(ChromeButton())
                    Button("Permitir") { store.resolveFiscalPermission(allow: true, always: false) }
                        .buttonStyle(ChromeButton(primary: true))
                        .keyboardShortcut(.defaultAction)
                }
            }
            .padding(22)
            .frame(width: 460)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(Theme.line, lineWidth: 1))
            .shadow(color: .black.opacity(0.4), radius: 24, y: 10)
        }
    }

    private func meetingPermissionCard(_ meeting: MeetingTask) -> some View {
        let names = meeting.participantIDs.compactMap { id in
            store.actors.first { $0.id == id }.map { "\($0.agent.name) (\($0.agent.modelLabel))" }
        }.joined(separator: "\n")
        return ZStack {
            Color.black.opacity(0.55).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 14) {
                Label(store.pendingFeedbackRounds[meeting.id] != nil
                      ? "Reunir de novo e reavaliar pelo seu feedback?"
                      : "Iniciar pauta — \(meeting.kindLabel)?", systemImage: "person.3.fill")
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                Text(store.pendingFeedbackRounds[meeting.id].map { feedbackRounds in
                    "Assunto: \(meeting.instruction)\n\nParticipantes:\n\(names)\n\nReavaliação a partir do seu feedback: \(feedbackRounds) rodada(s) de discussão, depois conclusão do relator e votação de todos. A Ata volta a \"Em processo\" e é atualizada ao fim."
                } ?? (meeting.kind == .alinhamentoDiretor
                    ? "Instrução do Diretor: \(meeting.instruction)\n\nParticipantes:\n\(names)\n\nAlinhamento com o Diretor: \(meeting.rounds) rodada(s) de conversa, conclusão do relator, votação de todos e delegação das tarefas pelo CEO. Os agentes só saem da sala após a Ata. Cada fala/voto é uma chamada ao modelo do agente."
                    : "Assunto: \(meeting.instruction)\n\nParticipantes:\n\(names)\n\nMesa Redonda rotativa: \(meeting.rounds) rodada(s), depois conclusão do relator e votação de todos (discordância gera até +2 rodadas de ajuste). Os agentes só saem da sala após a Ata. Cada fala/voto é uma chamada ao modelo do agente."))
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    Button("Negar") { store.resolveMeetingPermission(allow: false, always: false) }
                        .buttonStyle(ChromeButton())
                    Spacer()
                    Button("Permitir para sempre") { store.resolveMeetingPermission(allow: true, always: true) }
                        .buttonStyle(ChromeButton())
                    Button("Permitir") { store.resolveMeetingPermission(allow: true, always: false) }
                        .buttonStyle(ChromeButton(primary: true))
                        .keyboardShortcut(.defaultAction)
                }
            }
            .padding(22)
            .frame(width: 460)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(Theme.line, lineWidth: 1))
            .shadow(color: .black.opacity(0.4), radius: 24, y: 10)
        }
    }

    private func taskColor(_ status: AgentTaskStatus) -> Color {
        switch status {
        case .pending: return Color(hex: 0xE5B676)
        case .running: return Theme.accent
        case .done: return Color(hex: 0x7CD6BD)
        case .failed, .denied, .interrupted: return Color(hex: 0xE57C7C)
        }
    }

    private func detail(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 11)).foregroundStyle(Theme.muted)
            Text(value).font(.system(size: 13, weight: .medium)).lineLimit(2)
        }
    }

    /// Cérebro no tamanho do notebook do Diretor: só o grafo
    /// conectado do cofre Obsidian da empresa.
    @ViewBuilder
    private var brainPanel: some View {
        if store.brainPanelVisible {
            Color.black.opacity(0.45)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .zIndex(z("brain"))
            BrainGraphView(store: store) {
                store.brainPanelVisible = false
            }
            .padding(18)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .transition(.opacity.combined(with: .scale(scale: 0.985)))
            .zIndex(z("brain"))
        }
    }

    @ViewBuilder
    private var workspacePanels: some View {
            workspacePanelsA
            workspacePanelsB
            workspacePanelsC
    }

    @ViewBuilder
    private var workspacePanelsA: some View {
            atasPanel.zIndex(z("atas"))
            meetingPanel.zIndex(z("meeting"))
            fiscalPanel.zIndex(z("fiscal"))
            tiPanel.zIndex(z("ti"))
            ceoPanel.zIndex(z("ceo"))
            companyDashboardPanel.zIndex(z("dashboard"))
            // Salas da empresa no mesmo padrão dos painéis gerais:
            // dentro da área do escritório, à esquerda deslizando.
            if showingCompanyRooms {
                companyRoomsPanel.zIndex(z("rooms"))
                    .padding(12)
                    .transition(.move(edge: .leading).combined(with: .opacity))
            }
    }

    @ViewBuilder
    private var workspacePanelsB: some View {
            notificationsPanel.zIndex(z("notifications"))
            if showingSettings { settingsPanel.zIndex(z("settings")) }
            infirmaryPanel.zIndex(z("infirmary"))
            tasksPanel.zIndex(z("tasks"))
            if showingFlows { flowsPanel.zIndex(z("flows")) }
            if showingFlowForm { flowFormPanel.zIndex(z("flowForm")) }
            taskDetailsPanel.zIndex(z("taskDetails"))
            // API e Skills dentro da área do escritório, à esquerda
            // deslizando, como as outras telas do workspace.
            if showingAPIs {
                APIListView(store: store) { showingAPIs = false }.zIndex(z("apis"))
                    .padding(12)
                    .transition(.move(edge: .leading).combined(with: .opacity))
            }
            if showingSkills {
                SkillListView(store: store) { showingSkills = false }.zIndex(z("skills"))
                    .padding(12)
                    .transition(.move(edge: .leading).combined(with: .opacity))
            }
            if showingModels {
                ModelLibraryView(store: store) { showingModels = false }.zIndex(z("models"))
                    .padding(12)
                    .transition(.move(edge: .leading).combined(with: .opacity))
            }
    }

    @ViewBuilder
    private var workspacePanelsC: some View {
            // Notebook do Diretor contido na área da empresa:
            // quase toda essa área, um pouco menor, com margem
            // igual dentro dela — sem cobrir a lista lateral de
            // agentes nem a faixa inferior de status/atividades.
            if store.directorPanelVisible {
                Color.black.opacity(0.45)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                DirectorDesktopView(store: store) {
                    store.directorPanelVisible = false
                }
                .padding(18)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .transition(.opacity.combined(with: .scale(scale: 0.985)))
                .zIndex(z("director"))
            }
            brainPanel
            if let flowID = flowDetailsID,
               let flow = allFlows.first(where: { $0.id == flowID }) {
                flowDetailsPanel(flow).zIndex(z("flowDetails"))
            }
    }

    @ViewBuilder
    private var workspaceScene: some View {
            VStack(spacing: 0) {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        if editingCompanyName {
                            HStack(spacing: 6) {
                                TextField("Nome da empresa", text: $companyNameDraft)
                                    .textFieldStyle(AppTextFieldStyle())
                                    .frame(width: 240)
                                    .onSubmit {
                                        store.setCompanyName(companyNameDraft)
                                        editingCompanyName = false
                                    }
                                Button("Salvar") {
                                    store.setCompanyName(companyNameDraft)
                                    editingCompanyName = false
                                }
                                .buttonStyle(ChromeButton(primary: true))
                                Button("Cancelar") { editingCompanyName = false }
                                    .buttonStyle(ChromeButton())
                            }
                        } else {
                            HStack(spacing: 8) {
                                Text(store.companyName).font(.system(size: 22, weight: .bold, design: .rounded))
                                Button {
                                    companyNameDraft = store.companyName == "Escritório" ? "" : store.companyName
                                    editingCompanyName = true
                                } label: {
                                    Image(systemName: "pencil").font(.system(size: 12)).foregroundStyle(Theme.muted)
                                }
                                .buttonStyle(.plain)
                                .help("Trocar pelo nome da empresa")
                                Menu {
                                    ForEach(store.companies) { company in
                                        Button {
                                            store.switchCompany(to: company.id)
                                        } label: {
                                            Label(company.name,
                                                  systemImage: company.id == store.currentCompanyID
                                                      ? "checkmark.circle.fill" : "building.2")
                                        }
                                    }
                                    Divider()
                                    Button { openCompanyRooms() } label: {
                                        Label("Setores…", systemImage: "square.grid.2x2")
                                    }
                                    Button {
                                        newCompanyName = ""
                                        newCompanyRoomKinds = [.marketing, .financeiro, .design]
                                        showingNewCompany = true
                                    } label: {
                                        Label("Nova empresa", systemImage: "plus.circle")
                                    }
                                    Button { showingRemoteCompany = true } label: {
                                        Label("Empresa remota…", systemImage: "antenna.radiowaves.left.and.right")
                                    }
                                    if store.companies.count > 1 {
                                        Divider()
                                        ForEach(store.companies.filter {
                                            $0.id != store.currentCompanyID
                                        }) { company in
                                            Button(role: .destructive) {
                                                companyToDelete = company
                                            } label: {
                                                Label("Excluir \(company.name)…",
                                                      systemImage: "trash")
                                            }
                                        }
                                        Text("Para excluir a empresa atual, troque de empresa antes.")
                                    }
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: "building.2")
                                        Image(systemName: "chevron.up.chevron.down")
                                            .font(.system(size: 9, weight: .bold))
                                    }
                                    .font(.system(size: 12))
                                    .foregroundStyle(Theme.muted)
                                    .padding(.horizontal, 8).padding(.vertical, 5)
                                    .background(Theme.panelLight, in: Capsule())
                                }
                                .menuStyle(.borderlessButton)
                                .fixedSize()
                                .help("Trocar de empresa, criar nova ou excluir outra")
                                companyRoomsButton
                                Button {
                                    showingCompanyDashboard.toggle()
                                    if showingCompanyDashboard {
                                        store.detailsVisible = false
                                        store.atasPanelVisible = false
                                        store.fiscalPanelVisible = false
                                        store.tiPanelVisible = false
                                        store.ceoPanelVisible = false
                                        store.meetingPanelID = nil
                                    }
                                } label: {
                                    Label("Empresa", systemImage: "building.2.fill")
                                        .font(.system(size: 12, weight: .semibold))
                                }
                                .buttonStyle(ChromeButton())
                                .help("Ver a empresa: setores, quem trabalha em cada um e o que está ativo ou parado")
                            }
                        }
                        Text("Visão isométrica").font(.system(size: 12)).foregroundStyle(Theme.muted)
                    }
                    Spacer()
                    HStack(spacing: 8) {
                        HStack(spacing: 7) {
                            StatusDot(active: store.isRunning)
                            Text(store.isRunning ? "AO VIVO" : "PAUSADO")
                                .font(.system(size: 10, weight: .bold, design: .monospaced)).tracking(1)
                        }
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(Theme.panelLight, in: Capsule())
                        if !activeMeetings.isEmpty {
                            HStack(spacing: 6) {
                                Image(systemName: "person.3.fill")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(Color(hex: 0xE5B676))
                                Text(activeMeetings.count == 1
                                     ? "Ata em andamento"
                                     : "\(activeMeetings.count) atas em andamento")
                                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                                    .tracking(0.5)
                                BrowsingDots(agents: activeMeetingParticipants)
                                HStack(spacing: 4) {
                                    ForEach(activeMeetingParticipants, id: \.id) { agent in
                                        Text(agent.name)
                                            .font(.system(size: 10, weight: .bold))
                                            .foregroundStyle(Color(hex: agent.identityColor.hex))
                                    }
                                }
                                .lineLimit(1)
                            }
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(Theme.panelLight, in: Capsule())
                            .fastTooltip(activeMeetings.map { meeting in
                                "\(meeting.title) — \((meeting.participantNames ?? []).joined(separator: ", "))"
                            }.joined(separator: "\n"))
                            .accessibilityLabel("Ata em andamento com \(activeMeetingParticipants.map(\.name).joined(separator: ", "))")
                        }
                        if !activeFlows.isEmpty {
                            Button {
                                showingFlows = true
                                if activeFlows.count == 1 {
                                    flowDetailsID = activeFlows.first?.id
                                    flowDetailsStepID = activeFlows.first?.current?.task.id
                                }
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "arrow.triangle.branch")
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundStyle(Theme.accent)
                                    if activeFlows.count == 1, let flow = activeFlows.first {
                                        // Pulsa só rodando de verdade;
                                        // pausado/aguardando, ponto parado.
                                        if flow.isRunning, let agent = flow.current?.agent {
                                            BrowsingDots(agents: [agent])
                                        } else {
                                            Circle().fill(Color(hex: 0xE5B676))
                                                .frame(width: 5, height: 5)
                                        }
                                        Text("Fluxo \(flowStateLabel(flow)) · Etapa \(flow.stepNumber) de \(flow.total)")
                                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                                            .tracking(0.5)
                                            .lineLimit(1)
                                        if let agent = flow.current?.agent {
                                            Text(agent.name)
                                                .font(.system(size: 10, weight: .bold))
                                                .foregroundStyle(Color(hex: agent.identityColor.hex))
                                                .lineLimit(1)
                                        }
                                    } else {
                                        BrowsingDots(agents: activeFlows.compactMap {
                                            $0.isRunning ? $0.current?.agent : nil
                                        })
                                        Text("\(activeFlows.count) fluxos em andamento")
                                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                                            .tracking(0.5)
                                            .lineLimit(1)
                                    }
                                }
                                .padding(.horizontal, 10).padding(.vertical, 6)
                                .background(Theme.panelLight, in: Capsule())
                                .overlay(Capsule().stroke(Theme.accent.opacity(0.55), lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                            .fastTooltip(activeFlows.map { flow in
                                let who = flow.current.map { flowAgentLabel($0.agent) } ?? ""
                                let elapsed = flowElapsedLabel(flow).map { " · \($0)" } ?? ""
                                return "\(flow.name) — etapa \(flow.stepNumber) de \(flow.total) · \(who) · \(flowStateLabel(flow))\(elapsed)"
                            }.joined(separator: "\n"))
                            .accessibilityLabel(activeFlows.map {
                                "Fluxo \($0.name) \(flowStateLabel($0)), etapa \($0.stepNumber) de \($0.total)"
                            }.joined(separator: "; "))
                        }
                        if !store.browsingAgents.isEmpty {
                            HStack(spacing: 6) {
                                Image(systemName: "globe")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(Theme.muted)
                                Text("Navegador em uso")
                                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                                    .tracking(0.5)
                                BrowsingDots(agents: store.browsingAgents)
                                HStack(spacing: 4) {
                                    ForEach(store.browsingAgents, id: \.id) { agent in
                                        Text(agent.name)
                                            .font(.system(size: 10, weight: .bold))
                                            .foregroundStyle(Color(hex: agent.identityColor.hex))
                                    }
                                }
                                .lineLimit(1)
                            }
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(Theme.panelLight, in: Capsule())
                            .accessibilityLabel("Navegador em uso por \(store.browsingAgents.map(\.name).joined(separator: ", "))")
                        }
                    }
                }
                .padding(.horizontal, 17).padding(.vertical, 12)
                OfficeViewport(store: store)
                    .saturation(crtEnabled ? 1 + 0.22 * crtIntensity : 1)
                    .contrast(crtEnabled ? 1 + 0.07 * crtIntensity : 1)
                    .brightness(crtEnabled ? 0.015 * crtIntensity : 0)
                    .overlay {
                        if crtEnabled { CRTOverlay(intensity: crtIntensity) }
                    }
                    .frame(minHeight: 260, maxHeight: .infinity)
                    .layoutPriority(1)
                HStack(spacing: 10) {
                    Image(systemName: "square.stack.3d.up").foregroundStyle(Theme.muted)
                    Text("Pixel art").font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.muted)
                    Toggle(isOn: $crtEnabled) {
                        Text("CRT").font(.system(size: 11, weight: .semibold, design: .monospaced))
                    }
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .help("Visual CRT na cena: scanlines, grade RGB e vinheta")
                    if crtEnabled {
                        Slider(value: $crtIntensity, in: 0.1...1)
                            .frame(width: 90)
                            .controlSize(.small)
                            .help("Intensidade do CRT")
                    }
                    Spacer()
                    Menu {
                        ForEach([0.5,1.0,2.0,4.0], id: \.self) { speed in
                            Button("\(speed.formatted())×") { store.speed = speed }
                        }
                    } label: {
                        Label("\(store.speed.formatted())×", systemImage: "speedometer")
                            .font(.system(size: 12, weight: .medium, design: .monospaced))
                    }.menuStyle(.borderlessButton).fixedSize()
                    Rectangle().fill(Theme.line).frame(width: 1,height: 18)
                    Button { store.setSceneZoom(store.zoom-0.25) } label: { Image(systemName: "minus") }
                        .buttonStyle(ChromeButton())
                    Button { store.resetSceneFit() } label: {
                        Text(store.zoom == 1 && store.scenePanX == 0 && store.scenePanY == 0 ? "Fit" : "\(Int(store.zoom*100))%").font(.system(size: 11, weight: .medium, design: .monospaced))
                    }.buttonStyle(.plain).help("Zoom Fit — planta inteira")
                    Button { store.setSceneZoom(store.zoom+0.25) } label: { Image(systemName: "plus") }
                        .buttonStyle(ChromeButton())
                }
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(Theme.panel)
            }
            .background(Theme.panel)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.line, lineWidth: 1))
    }

    @ViewBuilder
    private var workspaceOverlays: some View {
            detailsPopup.zIndex(z("details"))
            // Configurações do agente no mesmo lugar e padrão dos
            // detalhes: painel lateral esquerdo, deslizando, com a
            // cor e a borda do agente — mantendo a largura atual
            // das configurações (560), não a dos detalhes.
            if let target = editorTarget {
                AgentEditor(agent: target.agent, roomOptions: store.roomOptions,
                            colleagues: store.actors.map(\.agent),
                            apis: store.apis) { agent in
                    if target.agent == nil { store.add(agent) } else { store.edit(agent) }
                    editorTarget = nil
                } onCancel: { editorTarget = nil }
                .id(target.id)
                .padding(12)
                .transition(.move(edge: .leading).combined(with: .opacity))
                .zIndex(z("editor"))
            }
            workspacePanels
    }

    private func stageTrackingA<V: View>(_ v: V) -> some View {
        v
            .onChange(of: store.detailsVisible) { _, v in if v { bringPanelToFront("details") } }
            .onChange(of: store.tasksPanelVisible) { _, v in if v { bringPanelToFront("tasks") } }
            .onChange(of: showingFlows) { _, v in if v { bringPanelToFront("flows") } }
            .onChange(of: showingFlowForm) { _, v in if v { bringPanelToFront("flowForm") } }
            .onChange(of: store.atasPanelVisible) { _, v in if v { bringPanelToFront("atas") } }
            .onChange(of: store.fiscalPanelVisible) { _, v in if v { bringPanelToFront("fiscal") } }
            .onChange(of: store.tiPanelVisible) { _, v in if v { bringPanelToFront("ti") } }
            .onChange(of: store.ceoPanelVisible) { _, v in if v { bringPanelToFront("ceo") } }
            .onChange(of: store.infirmaryPanelVisible) { _, v in if v { bringPanelToFront("infirmary") } }
            .onChange(of: showingCompanyDashboard) { _, v in if v { bringPanelToFront("dashboard") } }
            .onChange(of: taskDetailsTaskID) { _, v in if v != nil { bringPanelToFront("taskDetails") } }
            .onChange(of: editorTarget?.id) { _, v in if v != nil { bringPanelToFront("editor") } }
    }

    private func stageTrackingB<V: View>(_ v: V) -> some View {
        v
            .onChange(of: showingCompanyRooms) { _, v in if v { bringPanelToFront("rooms") } }
            .onChange(of: showingAPIs) { _, v in if v { bringPanelToFront("apis") } }
            .onChange(of: showingSkills) { _, v in if v { bringPanelToFront("skills") } }
            .onChange(of: showingModels) { _, v in if v { bringPanelToFront("models") } }
            .scrollIndicators(.hidden)
            .onChange(of: showingSettings) { _, v in if v { bringPanelToFront("settings"); updateTokenSaved = KeychainStore.hasUsableKey(for: Self.githubTokenID); cfTokenSaved = KeychainStore.hasUsableKey(for: Self.cloudflareTokenID) } }
            .onChange(of: store.directorPanelVisible) { _, v in if v { bringPanelToFront("director") } }
            .onChange(of: store.brainPanelVisible) { _, v in if v { bringPanelToFront("brain") } }
            .onChange(of: flowDetailsID) { _, v in if v != nil { bringPanelToFront("flowDetails") } }
            .onChange(of: store.notificationsPanelVisible) { _, v in if v { bringPanelToFront("notifications") } }
            .onChange(of: store.meetingPanelID) { _, v in if v != nil { bringPanelToFront("meeting") } }
            .onChange(of: store.selectedID) { _, v in if v != nil && store.detailsVisible { bringPanelToFront("details") } }
    }

    private func stageAnimations<V: View>(_ v: V) -> some View {
        v
            .animation(.easeInOut(duration: 0.3), value: store.detailsVisible)
            .animation(.easeInOut(duration: 0.3), value: editorTarget?.id)
            .animation(.easeInOut(duration: 0.3), value: store.atasPanelVisible)
            .animation(.easeInOut(duration: 0.3), value: store.meetingPanelID)
            .animation(.easeInOut(duration: 0.3), value: store.fiscalPanelVisible)
            .animation(.easeInOut(duration: 0.3), value: store.tiPanelVisible)
            .animation(.easeInOut(duration: 0.3), value: store.ceoPanelVisible)
            .animation(.easeInOut(duration: 0.3), value: showingCompanyDashboard)
            .animation(.easeInOut(duration: 0.3), value: showingCompanyRooms)
            .animation(.easeInOut(duration: 0.3), value: store.notificationsPanelVisible)
            .animation(.easeInOut(duration: 0.3), value: store.infirmaryPanelVisible)
            .animation(.easeInOut(duration: 0.3), value: store.tasksPanelVisible)
            .animation(.easeInOut(duration: 0.3), value: taskDetailsTaskID)
            .animation(.easeInOut(duration: 0.3), value: showingAPIs)
            .animation(.easeInOut(duration: 0.3), value: showingSkills)
            .animation(.easeInOut(duration: 0.3), value: showingModels)
            .animation(.easeInOut(duration: 0.25), value: store.directorPanelVisible)
            .animation(.easeInOut(duration: 0.25), value: store.brainPanelVisible)
            .animation(.easeInOut(duration: 0.25), value: flowDetailsID)
    }

    private var workspaceStage: some View {
        stageAnimations(stageTrackingB(stageTrackingA(
            ZStack(alignment: .topLeading) {
                workspaceScene
                workspaceOverlays
            }
        )))
    }

    @ViewBuilder
    private var updateBanner: some View {
            if !updatePhase.isEmpty {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Atualização automática: \(updatePhase)")
                        .font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.text)
                }
                .padding(.horizontal, 14).padding(.vertical, 9)
                .background(Theme.panelLight, in: Capsule())
                .overlay(Capsule().stroke(Theme.accent, lineWidth: 1))
                .frame(maxWidth: .infinity, alignment: .center)
                .zIndex(999)
                .allowsHitTesting(false)
            }
    }

    private var workspace: some View {
        VStack(spacing: 14) {
            workspaceStage
            bottomTasksPanel
            updateBanner
        }
        .task {
            LauncherController.shared.install()
            while !Task.isCancelled {
                await checkForUpdate(force: false)
                try? await Task.sleep(nanoseconds: 3600 * 1_000_000_000)
            }
        }
    }

    /// Linha única da faixa inferior: responsável na cor dele e
    /// descrição da tarefa, sempre numa linha só.
    private struct BottomTaskRow: Identifiable {
        let id: String
        let responsible: String
        let color: Color
        let taskTitle: String
        var time: Date? = nil
        var pulsing = false
        var isCEOMissionParent = false
        var missionText: String? = nil
        let agentID: UUID
        let taskID: UUID
    }

    private func bottomTaskText(_ text: String) -> String {
        let cleaned = text.components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return cleaned.isEmpty ? "Tarefa sem descrição" : cleaned
    }

    /// Tarefas recentes: só tarefas dos agentes já encerradas
    /// (concluídas, com erro, negadas ou interrompidas), da mais
    /// recente para a mais antiga. Sem atas, Fiscal ou TI.
    private var recentBottomTasks: [BottomTaskRow] {
        store.actors.flatMap { actor in
            actor.agent.tasks
                .filter { $0.status != .running && $0.status != .pending }
                .map { task in
                    (actor: actor, task: task,
                     date: task.finishedAt ?? task.createdAt)
                }
        }
        .sorted { $0.date > $1.date }
        .prefix(20)
        .map { entry in
            BottomTaskRow(
                id: "recent-task-\(entry.task.id.uuidString)",
                responsible: entry.actor.agent.name,
                color: Color(hex: entry.actor.agent.identityColor.hex),
                taskTitle: bottomTaskText(entry.task.title)
                    + " · \(entry.task.status.rawValue)",
                time: entry.date,
                agentID: entry.actor.id,
                taskID: entry.task.id)
        }
    }

    /// Tarefas em processo: só tarefas dos agentes executando
    /// agora. Sem atas, Fiscal, TI, rotinas ou NPC. A missão-mãe
    /// do CEO só aparece se nenhuma tentativa dela estiver
    /// executando, para não duplicar a mesma tarefa.
    private var inProcessBottomTasks: [BottomTaskRow] {
        let runningAttemptMissionIDs = Set(store.actors.flatMap { actor in
            actor.agent.tasks.compactMap { task in
                task.status == .running ? task.ceoMissionTaskID : nil
            }
        })
        return store.actors.flatMap { actor in
            actor.agent.tasks
                .filter { task in
                    task.status == .running
                        && !(task.isCEOMissionParent
                             && runningAttemptMissionIDs.contains(task.id))
                }
                .map { task -> BottomTaskRow in
                    var title = bottomTaskText(task.title)
                    if let step = task.log?.last?.text {
                        let cleanedStep = bottomTaskText(step)
                        if cleanedStep.count <= 44,
                           !title.localizedCaseInsensitiveContains(cleanedStep) {
                            title += " · \(cleanedStep)"
                        }
                    }
                    return BottomTaskRow(
                        id: "running-task-\(task.id.uuidString)",
                        responsible: actor.agent.name,
                        color: Color(hex: actor.agent.identityColor.hex),
                        taskTitle: title,
                        pulsing: true,
                        agentID: actor.id,
                        taskID: task.id)
                }
        }
    }

    /// Tarefas não realizadas: só tarefas com erro, da mais
    /// recente para a mais antiga.
    private var failedBottomTasks: [BottomTaskRow] {
        store.actors.flatMap { actor in
            actor.agent.tasks
                .filter { $0.status == .failed }
                .map { task in
                    (actor: actor, task: task,
                     date: task.finishedAt ?? task.createdAt)
                }
        }
        .sorted { $0.date > $1.date }
        .prefix(20)
        .map { entry in
            BottomTaskRow(
                id: "failed-task-\(entry.task.id.uuidString)",
                responsible: entry.actor.agent.name,
                color: Color(hex: entry.actor.agent.identityColor.hex),
                taskTitle: bottomTaskText(entry.task.title),
                time: entry.date,
                isCEOMissionParent: entry.task.isCEOMissionParent,
                missionText: entry.task.isCEOMissionParent
                    ? entry.task.instruction : nil,
                agentID: entry.actor.id,
                taskID: entry.task.id)
        }
    }

    private func bottomTaskLine(_ row: BottomTaskRow) -> some View {
        Button {
            taskDetailsAgentID = row.agentID
            taskDetailsTaskID = row.taskID
        } label: {
            HStack(alignment: .center, spacing: 7) {
                SidebarActivityDot(color: row.color,
                                   pulsing: row.pulsing,
                                   diameter: 7,
                                   strokeColor: Theme.panel)
                Text(row.responsible)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(row.color)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .layoutPriority(2)
                Text("—")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.muted)
                    .lineLimit(1)
                Text(row.taskTitle)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.muted)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .layoutPriority(1)
                Spacer(minLength: 0)
                if let time = row.time {
                    Text(time, style: .time)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(Theme.muted)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("\(row.responsible) — \(row.taskTitle)")
        .accessibilityLabel("Abrir detalhes da tarefa de \(row.responsible): \(row.taskTitle)")
    }

    /// Linha de tarefa não realizada, com refazer, detalhes e
    /// excluir só em ícone.
    private func bottomFailedTaskLine(_ row: BottomTaskRow) -> some View {
        HStack(alignment: .center, spacing: 7) {
            SidebarActivityDot(color: row.color,
                               pulsing: false,
                               diameter: 7,
                               strokeColor: Theme.panel)
            Text(row.responsible)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(row.color)
                .lineLimit(1)
                .truncationMode(.tail)
                .layoutPriority(2)
            Text("—")
                .font(.system(size: 12))
                .foregroundStyle(Theme.muted)
                .lineLimit(1)
            Text(row.taskTitle)
                .font(.system(size: 12))
                .foregroundStyle(Theme.muted)
                .lineLimit(1)
                .truncationMode(.tail)
                .layoutPriority(1)
            Spacer(minLength: 0)
            Button {
                if row.isCEOMissionParent, let mission = row.missionText {
                    store.ceoGiveMission(mission)
                } else {
                    store.repeatTask(agentID: row.agentID, taskID: row.taskID)
                }
            } label: { Image(systemName: "arrow.clockwise") }
            .help("Refazer tarefa")
            .accessibilityLabel("Refazer tarefa")
            Button {
                taskDetailsAgentID = row.agentID
                taskDetailsTaskID = row.taskID
            } label: { Image(systemName: "list.bullet.rectangle") }
            .help("Detalhes da tarefa")
            .accessibilityLabel("Detalhes da tarefa")
            Button {
                store.removeTask(agentID: row.agentID, taskID: row.taskID)
            } label: { Image(systemName: "trash") }
            .foregroundStyle(Color(hex: 0xE57C7C))
            .help("Excluir tarefa")
            .accessibilityLabel("Excluir tarefa")
        }
        .buttonStyle(.plain)
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(Theme.accent)
        .frame(maxWidth: .infinity, alignment: .leading)
        .help("\(row.responsible) — \(row.taskTitle)")
    }

    @ViewBuilder
    private func bottomTaskColumn(title: String,
                                  systemImage: String,
                                  rows: [BottomTaskRow],
                                  emptyText: String,
                                  failedActions: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Label(title, systemImage: systemImage)
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(1)
                Spacer(minLength: 0)
                Text("\(rows.count)")
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Theme.muted)
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(Theme.panelLight, in: Capsule())
                    .lineLimit(1)
            }
            ThinScrollView {
                VStack(alignment: .leading, spacing: 7) {
                    if rows.isEmpty {
                        HStack(alignment: .center, spacing: 7) {
                            Circle().fill(Theme.muted).frame(width: 7, height: 7)
                            Text(emptyText)
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.muted)
                                .lineLimit(1)
                                .truncationMode(.tail)
                            Spacer(minLength: 0)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    ForEach(rows) { row in
                        if failedActions {
                            bottomFailedTaskLine(row)
                        } else {
                            bottomTaskLine(row)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.trailing, 4)
            }
            .frame(height: 59)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Parte inferior no tamanho de antes, com espaço para três
    /// linhas, dividida lado a lado: Atividades recentes,
    /// Tarefas em processo e Tarefas não realizadas. Cada item
    /// em uma única linha, com o responsável na cor dele.
    private var bottomTasksPanel: some View {
        HStack(alignment: .top, spacing: 14) {
            bottomTaskColumn(
                title: "Atividades recentes",
                systemImage: "clock.arrow.circlepath",
                rows: recentBottomTasks,
                emptyText: "Nenhuma atividade recente ainda.")
            Rectangle().fill(Theme.line).frame(width: 1, height: 85)
            bottomTaskColumn(
                title: "Tarefas em processo",
                systemImage: "bolt.fill",
                rows: inProcessBottomTasks,
                emptyText: "Nenhuma tarefa em processo agora.")
            Rectangle().fill(Theme.line).frame(width: 1, height: 85)
            bottomTaskColumn(
                title: "Tarefas não realizadas",
                systemImage: "exclamationmark.triangle",
                rows: failedBottomTasks,
                emptyText: "Nenhuma tarefa com erro.",
                failedActions: true)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .frame(height: 105)
        .fixedSize(horizontal: false, vertical: true)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.line, lineWidth: 1))
    }
}

struct ChromeButton: ButtonStyle {
    var primary = false
    /// Botão só ícone da barra superior: tamanho padrão único,
    /// levemente retangular, ícone centralizado no mesmo tamanho.
    var topIcon = false
    /// Botão principal da barra superior (Adicionar agente): mesma
    /// altura dos ícones, levemente retangular com texto.
    var topPrimary = false
    /// Botão enxuto de largura total, para áreas laterais estreitas
    /// (detalhe do arquivo no notebook do Diretor).
    var compact = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: topIcon ? 15 : (compact ? 11.5 : 12),
                          weight: .semibold))
            .lineLimit(compact ? 1 : nil)
            .frame(width: topIcon ? 38 : nil,
                   height: (topIcon || topPrimary) ? 32 : nil)
            .frame(maxWidth: compact ? .infinity : nil,
                   alignment: .leading)
            .padding(.horizontal, topIcon ? 0 : (compact ? 9 : 11))
            .padding(.vertical, (topIcon || topPrimary) ? 0 : (compact ? 5 : 7))
            .foregroundStyle(primary ? Theme.background : Theme.text)
            .background(primary ? Theme.accent : Theme.panelLight, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(primary ? Theme.accent : Theme.line, lineWidth: 1))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}


/// Painel central arrastável pelo cabeçalho, sem animação de
/// surgimento: abre e fecha direto. A posição fica lembrada
/// entre aberturas e o cabeçalho nunca some da janela.
struct DraggablePanel<Content: View>: View {
    let id: String
    @ViewBuilder let content: () -> Content
    @State private var offset: CGSize
    @State private var panelSize: CGSize = .zero
    @GestureState private var drag: CGSize = .zero

    init(id: String, @ViewBuilder content: @escaping () -> Content) {
        self.id = id
        self.content = content
        let defaults = UserDefaults.standard
        _offset = State(initialValue: CGSize(
            width: defaults.double(forKey: "panelOffset.\(id).x"),
            height: defaults.double(forKey: "panelOffset.\(id).y")))
    }

    var body: some View {
        GeometryReader { geo in
            let current = clamped(CGSize(width: offset.width + drag.width,
                                         height: offset.height + drag.height),
                                  in: geo.size)
            ZStack {
                content()
                    .background(GeometryReader { proxy in
                        Color.clear.preference(key: PanelSizeKey.self, value: proxy.size)
                    })
                    .offset(current)
                if panelSize.width > 40 {
                    // Faixa do cabeçalho (sem cobrir botões da direita).
                    Color.clear
                        .frame(width: max(0, panelSize.width - 140), height: 54)
                        .contentShape(Rectangle())
                        .position(x: (geo.size.width - panelSize.width) / 2 + current.width
                                    + max(0, panelSize.width - 140) / 2,
                                  y: (geo.size.height - panelSize.height) / 2 + current.height + 27)
                        .gesture(DragGesture(minimumDistance: 3)
                            .updating($drag) { value, state, _ in state = value.translation }
                            .onEnded { value in
                                offset = clamped(CGSize(width: offset.width + value.translation.width,
                                                        height: offset.height + value.translation.height),
                                                 in: geo.size)
                                UserDefaults.standard.set(offset.width, forKey: "panelOffset.\(id).x")
                                UserDefaults.standard.set(offset.height, forKey: "panelOffset.\(id).y")
                            })
                        .onHover { inside in
                            if inside { NSCursor.openHand.push() } else { NSCursor.pop() }
                        }
                        .help("Arraste pelo cabeçalho para mover o painel")
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .onPreferenceChange(PanelSizeKey.self) { panelSize = $0 }
        }
    }

    private func clamped(_ proposed: CGSize, in container: CGSize) -> CGSize {
        guard panelSize.width > 0, container.width > 0 else { return proposed }
        // Pelo menos 130pt de largura e o cabeçalho sempre visíveis.
        let maxX = max(0, (container.width + panelSize.width) / 2 - 130)
        let minTop = min(0, (container.height - panelSize.height) / 2)
        let top = (container.height - panelSize.height) / 2 + proposed.height
        let clampedTop = min(max(top, minTop - 12), max(minTop - 12, container.height - 64))
        return CGSize(width: min(max(proposed.width, -maxX), maxX),
                      height: clampedTop - (container.height - panelSize.height) / 2)
    }
}

private struct PanelSizeKey: PreferenceKey {
    static var defaultValue: CGSize = .zero
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) { value = nextValue() }
}

extension View {
    func draggablePanel(id: String) -> some View {
        DraggablePanel(id: id) { self }
    }
    /// Painel central (Nova pauta): no centro da janela, direto.
    func centeredPanel() -> some View {
        self
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
    }
    /// Painel geral: à esquerda, deslizando da esquerda.
    func leftSlidingPanel() -> some View {
        self
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .transition(.move(edge: .leading).combined(with: .opacity))
    }
}

/// Cabeçalho padrão dos painéis internos (Atas/Pautas/Tarefas):
/// ícone amarelo, título branco, subtítulo cinza-azulado e X circular.
struct AppPanelHeader: View {
    let icon: String
    let title: String
    var subtitle: String? = nil
    var onClose: (() -> Void)? = nil
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon).foregroundStyle(Theme.gold)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 15, weight: .bold, design: .rounded))
                if let subtitle {
                    Text(subtitle).font(.system(size: 11)).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer()
            if let onClose {
                Button { onClose() } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 17)).foregroundStyle(Theme.muted)
                }
                .buttonStyle(.plain)
                .help("Fechar")
            }
        }
    }
}

/// Campo de texto no visual interno do app.
struct AppTextFieldStyle: TextFieldStyle {
    func _body(configuration: TextField<Self._Label>) -> some View {
        configuration
            .textFieldStyle(.plain)
            .font(.system(size: 12))
            .foregroundStyle(Theme.text)
            .padding(.horizontal, 9).padding(.vertical, 6)
            .background(Theme.panelLight, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.line, lineWidth: 1))
    }
}

extension View {
    /// Painel interno do app: azul-marinho quase preto, borda dourada fina.
    func appPanel() -> some View {
        self
            .background(Theme.panel.opacity(0.98), in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.gold.opacity(0.45), lineWidth: 1))
            .shadow(color: .black.opacity(0.45), radius: 18, y: 8)
            .foregroundStyle(Theme.text)
            .tint(Theme.accent)
            .preferredColorScheme(.dark)
    }
    /// Cartão interno dos painéis.
    func appCard() -> some View {
        self
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.panelLight, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.line, lineWidth: 1))
    }
}


/// Formulário de nova Pauta: tipo, assunto, participantes, relator e rodadas.
struct MeetingForm: View {
    @ObservedObject var store: OfficeStore
    /// Ata de origem quando é "Refazer": pré-preenche assunto,
    /// participantes, relator e rodadas, tudo editável. Iniciar cria
    /// uma pauta nova, sem apagar nem alterar a Ata original.
    var redoOf: MeetingTask? = nil
    var onClose: () -> Void
    @State private var showingPasteKeys = false
    @State private var kind: PautaKind = .mesaRedonda
    @State private var instruction = ""
    @State private var selected: Set<UUID> = []
    @State private var leaderID: UUID?
    @State private var rounds = 2

    private var configured: [ActorState] { store.actors.filter { $0.agent.isConfigured } }
    private var canStart: Bool {
        !instruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && selected.count >= 2
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                AppPanelHeader(icon: "person.3.fill",
                               title: redoOf == nil ? "Nova pauta" : "Refazer pauta",
                               subtitle: kind == .alinhamentoDiretor ? "Alinhamento com o Diretor na sala de reuniões" : "Mesa Redonda na sala de reuniões",
                               onClose: onClose)
            }
            HStack(spacing: 12) {
                Picker("Tipo de pauta", selection: $kind) {
                    ForEach(PautaKind.allCases) { pautaKind in
                        Text(pautaKind.rawValue).tag(pautaKind)
                    }
                }
                .frame(width: 230)
                Spacer()
            }
            Text(kind.summary + (kind == .alinhamentoDiretor
                ? " Você seleciona os participantes e as rodadas e passa a sua instrução. O CEO entra sempre que estiver configurado e, ao fim, delega quem fica responsável por cada tarefa, gerando as tarefas de verdade. A Ata registra a sua instrução, as conclusões, as decisões e as delegações."
                : " Você define as rodadas; cada agente, um por um, pode aprimorar, discordar da última alteração defendendo uma opinião anterior, ou adicionar uma ideia nova. No fim, o relator propõe a conclusão, todos votam (discordância gera até +2 rodadas de ajuste) e a Ata fica na pilha da mesa. Os agentes só saem da sala após a conclusão."))
                .font(.system(size: 12)).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            if !store.agentsMissingKeys.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "key.slash.fill").foregroundStyle(Color(hex: 0xE5B676))
                    Text("Sem chave no cofre: \(store.agentsMissingKeys.joined(separator: ", ")). Cole as chaves no cofre, sem senha, para os modelos responderem.")
                        .font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button { showingPasteKeys = true } label: {
                        Label("Colar chaves no cofre", systemImage: "key.fill")
                    }
                    .buttonStyle(ChromeButton(primary: true))
                }
                .padding(10)
                .background(Color(hex: 0xE5B676).opacity(0.12), in: RoundedRectangle(cornerRadius: 9))
            }
            MultilineTextField(placeholder: kind == .alinhamentoDiretor ? "Sua instrução de alinhamento: o que está falhando, o que precisa mudar, o elogio, a correção de rumo…" : "Assunto para resolver na hora…",
                               text: $instruction, minLines: 3, maxLines: 6) {
                guard canStart else { return }
                let participants = store.actors.map(\.id).filter { selected.contains($0) }
                store.startMeeting(instruction: instruction.trimmingCharacters(in: .whitespacesAndNewlines),
                                   participantIDs: participants,
                                   leaderID: leaderID ?? participants[0],
                                   rounds: rounds, kind: kind)
                onClose()
            }
            Text("PARTICIPANTES").font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundStyle(Theme.muted)
            ThinScrollView {
            VStack(spacing: 7) {
                ForEach(store.actors) { actor in
                    HStack(spacing: 9) {
                        Toggle("", isOn: Binding(
                            get: { selected.contains(actor.id) },
                            set: { on in
                                if on { selected.insert(actor.id) } else { selected.remove(actor.id) }
                                if leaderID == nil || !selected.contains(leaderID!) {
                                    leaderID = selected.first
                                }
                            }))
                            .toggleStyle(.checkbox)
                            .disabled(!actor.agent.isConfigured)
                        AgentAvatar(appearance: actor.agent.appearance, identityColor: actor.agent.identityColor.hex)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(actor.agent.name).font(.system(size: 13, weight: .semibold))
                            Text(actor.agent.isConfigured ? actor.agent.modelLabel : "Vazio · sem modelo (não participa)")
                                .font(.system(size: 11)).foregroundStyle(Theme.muted)
                        }
                        Spacer()
                        if leaderID == actor.id && selected.contains(actor.id) {
                            Text("RELATOR").font(.system(size: 9, weight: .bold, design: .monospaced))
                                .padding(.horizontal, 7).padding(.vertical, 3)
                                .background(Theme.accent.opacity(0.25), in: Capsule())
                        }
                    }
                    .padding(8)
                    .background(Theme.panelLight, in: RoundedRectangle(cornerRadius: 9))
                    .opacity(actor.agent.isConfigured ? 1 : 0.55)
                }
            }
            }
            .frame(maxHeight: 240)
            HStack(spacing: 14) {
                Picker("Líder/relator", selection: Binding(
                    get: { leaderID ?? selected.first ?? UUID() },
                    set: { leaderID = $0 })) {
                    ForEach(configured.filter { selected.contains($0.id) }) { actor in
                        Text(actor.agent.name).tag(actor.id)
                    }
                }
                .frame(width: 220)
                Stepper("Rodadas: \(rounds)", value: $rounds, in: 1...5)
                Spacer()
            }
            Text(kind == .alinhamentoDiretor
                ? "Fechamento: conclusão do relator + votação de todos. Depois, o CEO delega as tarefas aos responsáveis (cada tarefa passa pela permissão normal)."
                : "Fechamento: conclusão do relator + votação de todos. Discordância relevante gera rodada extra de ajuste, até +2, e vota de novo.")
                .font(.system(size: 11)).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            if !store.meetings.isEmpty {
                Divider().overlay(Theme.line)
                Text("ATAS NA PILHA").font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(Theme.muted)
                ForEach(store.meetings.prefix(4)) { meeting in
                    Button {
                        store.meetingPanelID = meeting.id
                        onClose()
                    } label: {
                        HStack {
                            Text(meeting.title).font(.system(size: 12)).lineLimit(1)
                            Spacer()
                            Text(meeting.ataStatusLabel).font(.system(size: 11)).foregroundStyle(Theme.muted)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            HStack {
                Button("Cancelar") { onClose() }.buttonStyle(ChromeButton())
                Spacer()
                Button("Iniciar pauta") {
                    let participants = store.actors.map(\.id).filter { selected.contains($0) }
                    store.startMeeting(instruction: instruction.trimmingCharacters(in: .whitespacesAndNewlines),
                                       participantIDs: participants,
                                       leaderID: leaderID ?? participants[0],
                                       rounds: rounds, kind: kind)
                    onClose()
                }
                .buttonStyle(ChromeButton(primary: true))
                .disabled(!canStart)
            }
        }
        .padding(22)
        .frame(width: 540)
        .frame(maxHeight: 760)
        .appPanel()
        .foregroundStyle(Theme.text)
        .sheet(isPresented: $showingPasteKeys) {
            PasteKeysView(store: store) { showingPasteKeys = false }
        }
        .onAppear {
            if let redoOf {
                instruction = redoOf.instruction
                kind = redoOf.kind ?? .mesaRedonda
                let configuredIDs = Set(configured.map(\.id))
                selected = Set(redoOf.participantIDs).intersection(configuredIDs)
                if selected.count < 2 { selected = configuredIDs }
                leaderID = selected.contains(redoOf.leaderID) ? redoOf.leaderID : selected.first
                rounds = min(max(redoOf.rounds, 1), 5)
            } else {
                selected = Set(configured.map(\.id))
                leaderID = configured.first?.id
            }
        }
    }
}



/// Caminho principal sem senha: colar as chaves direto no cofre do
/// app, um campo por modelo/API sem chave. Não toca o Keychain.
struct PasteKeysView: View {
    @ObservedObject var store: OfficeStore
    var onClose: () -> Void
    @State private var drafts: [UUID: String] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                AppPanelHeader(icon: "key.fill", title: "Colar chaves no cofre",
                               subtitle: "Chaves dos modelos e APIs, sem senha do macOS",
                               onClose: onClose)
            }
            Text("Sem senha do macOS: cole a chave de cada modelo e ela fica no cofre do app. Pegar chave abre a página do provedor. Campo vazio é ignorado. API sem autenticação não aparece aqui.")
                .font(.system(size: 12)).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            if store.missingKeyEntries.isEmpty {
                Text("Nenhum cadastro sem chave no cofre.").font(.system(size: 12)).foregroundStyle(Theme.muted)
            } else {
                ThinScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(store.missingKeyEntries, id: \.id) { entry in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(entry.label).font(.system(size: 12, weight: .semibold))
                                HStack(spacing: 8) {
                                    SecureField("Cole a chave aqui", text: Binding(
                                        get: { drafts[entry.id] ?? "" },
                                        set: { drafts[entry.id] = $0 }))
                                        .textFieldStyle(AppTextFieldStyle())
                                    if let provider = entry.provider {
                                        PegarChaveButton(provider: provider, endpoint: entry.endpoint)
                                    } else if let url = URL(string: entry.apiBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)),
                                              url.scheme == "https" || url.scheme == "http" {
                                        Link(destination: url) {
                                            Label("Pegar chave", systemImage: "key.fill")
                                        }
                                        .help("Abrir a página da API no navegador")
                                    }
                                }
                            }
                        }
                    }
                }
            }
            HStack {
                Spacer()
                Button("Cancelar") { onClose() }.buttonStyle(ChromeButton())
                Button {
                    store.savePastedKeys(drafts)
                    onClose()
                } label: { Label("Salvar no cofre", systemImage: "lock.fill") }
                .buttonStyle(ChromeButton(primary: true))
                .disabled(drafts.values.allSatisfy { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
            }
        }
        .padding(22)
        .frame(width: 520, height: 480)
        .appPanel()
        .foregroundStyle(Theme.text)
    }
}

/// Tela API: cadastro reutilizável de APIs externas do escritório.
/// São APIs que os agentes poderão usar; vinculadas, nome + descrição
/// entram no contexto do agente (a chave nunca vai ao LLM).
struct APIListView: View {
    @ObservedObject var store: OfficeStore
    var onClose: () -> Void
    @State private var editorTarget: APIEditorTarget?
    @State private var confirmDelete: ExternalAPIConfig?
    @State private var showingPasteKeys = false
    @State private var showingLibrary = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                AppPanelHeader(icon: "key.fill", title: "APIs do escritório",
                               subtitle: "APIs externas vinculáveis aos agentes")
                    .fixedSize(horizontal: true, vertical: false)
                Spacer()
                Button { onClose() } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(Theme.muted)
            }
            HStack(spacing: 8) {
                Button { showingLibrary = true } label: {
                    Label("Biblioteca de APIs", systemImage: "books.vertical.fill")
                        .lineLimit(1).fixedSize(horizontal: true, vertical: false)
                }
                .buttonStyle(ChromeButton(primary: true))
                .help("Abrir as APIs sugeridas para escolher e adicionar")
                Button {
                    editorTarget = .new
                } label: { Label("Adicionar API", systemImage: "plus.circle.fill")
                        .lineLimit(1).fixedSize(horizontal: true, vertical: false) }
                    .buttonStyle(ChromeButton(primary: true))
                Spacer()
            }
            HStack(spacing: 10) {
                Button { showingPasteKeys = true } label: {
                    Label("Colar chaves no cofre (sem senha)", systemImage: "key.fill")
                }
                .buttonStyle(ChromeButton())
                .help("Colar as chaves dos modelos e das APIs com autenticação direto no cofre do app, sem senha do macOS")
                if !store.legacyKeysNotice.isEmpty {
                    Text(store.legacyKeysNotice).font(.system(size: 11)).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Text("Cadastre APIs externas reutilizáveis e vincule aos agentes que poderão usá-las. O agente recebe nome e descrição no contexto das tarefas, rotinas e pautas — a chave fica no cofre do app (Application Support, só do seu usuário, sem senha do macOS) e nunca é enviada ao modelo. Áudio: cada motor de narração é uma API própria e vários ficam vinculados; só um fica ATIVO, e o ativo é o principal — pedido sem nomear motor usa ele, pedido pelo nome usa aquela API sem trocar o principal.")
                .font(.system(size: 12)).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            ThinScrollView {
                VStack(spacing: 8) {
                    if store.apis.isEmpty {
                        Text("Nenhuma API cadastrada. Toque em Adicionar API para cadastrar a primeira.")
                            .font(.system(size: 12)).foregroundStyle(Theme.muted)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    ForEach(store.apis) { api in
                        HStack(spacing: 10) {
                            Image(systemName: "key.fill").foregroundStyle(Theme.accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(api.name).font(.system(size: 13, weight: .semibold))
                                    .lineLimit(2).truncationMode(.tail)
                                    .fixedSize(horizontal: false, vertical: true)
                                Text(api.apiDescription.isEmpty ? api.baseURL : api.apiDescription)
                                    .font(.system(size: 11)).foregroundStyle(Theme.muted).lineLimit(1)
                                Text("\(api.baseURL) · \(api.authType.rawValue) · vinculada a \(store.actors.filter { $0.agent.apiIDs.contains(api.id) }.count) agente(s)")
                                    .font(.system(size: 10, design: .monospaced)).foregroundStyle(Theme.muted).lineLimit(1)
                                if api.isNarrationAPI {
                                    Text(api.isEnabled
                                         ? "ÁUDIO ATIVO PRINCIPAL — pedido sem nome usa este motor"
                                         : "áudio vinculado — só entra quando o pedido nomeia este motor")
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundStyle(api.isEnabled ? Theme.accent : Theme.muted)
                                        .lineLimit(1)
                                }
                            }
                            Spacer()
                            Toggle("", isOn: Binding(
                                get: { api.isEnabled },
                                set: { store.setAPIEnabled(api.id, enabled: $0) }))
                                .toggleStyle(.switch).tint(Theme.accent)
                                .labelsHidden()
                                .help(api.isNarrationAPI
                                      ? (api.isEnabled
                                         ? "Desativar: nenhum áudio principal até ativar outro"
                                         : "Ativar como principal: desativa os outros áudios, que seguem vinculados e utilizáveis pelo nome")
                                      : (api.isEnabled ? "Desativar API" : "Ativar API"))
                            Button("Editar") {
                                editorTarget = .edit(api)
                            }
                            .buttonStyle(ChromeButton())
                            Button { confirmDelete = api } label: { Image(systemName: "trash") }
                                .buttonStyle(ChromeButton())
                                .help("Excluir API")
                        }
                        .padding(10)
                        .background(Theme.panelLight, in: RoundedRectangle(cornerRadius: 10))
                        .opacity(api.isEnabled ? 1 : 0.55)
                    }
                }
            }
        }
        .padding(22)
        // Tela de APIs preenche a altura da área do escritório
        // até embaixo, sem ficar curta com vazio abaixo.
        .frame(width: 640)
        .frame(maxHeight: .infinity)
        .appPanel()
        .foregroundStyle(Theme.text)
        .sheet(item: $editorTarget) { target in
            APIEditor(store: store, api: target.api, isPreset: target.isPreset) { editorTarget = nil }
        }
        .sheet(isPresented: $showingLibrary) {
            APILibraryView(store: store) { preset in
                showingLibrary = false
                if let preset {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                        editorTarget = .preset(preset)
                    }
                }
            }
        }
        .sheet(isPresented: $showingPasteKeys) {
            PasteKeysView(store: store) { showingPasteKeys = false }
        }
        .confirmationDialog("Excluir esta API?", isPresented: Binding(
            get: { confirmDelete != nil },
            set: { if !$0 { confirmDelete = nil } }), titleVisibility: .visible) {
            if let api = confirmDelete {
                Button("Excluir \(api.name)", role: .destructive) {
                    store.removeAPI(api.id)
                    confirmDelete = nil
                }
            }
            Button("Cancelar", role: .cancel) { confirmDelete = nil }
        } message: {
            Text("A API será desvinculada dos agentes e a chave apagada do cofre do app.")
        }
    }
}


/// Biblioteca de APIs: janela separada com as opções sugeridas
/// em grade legível. A tela principal mostra só as adicionadas.
struct APILibraryView: View {
    @ObservedObject var store: OfficeStore
    var onPick: (ExternalAPIConfig?) -> Void

    private struct Item: Identifiable {
        let id: String
        let icon: String
        let title: String
        let detail: String
        let cost: String
        let preset: ExternalAPIConfig
        let marker: String
        /// Pegar chave/token fica só na tela interna do editor,
        /// onde a chave é colada — Biblioteca externa sem botão
        /// para não confundir o fluxo.
        var keyURL: String? = nil
        var keyLabel: String = "Pegar chave"
    }

    private var items: [Item] {
        [
            Item(id: "obsidian", icon: "brain.head.profile", title: "Obsidian · Cérebro da empresa",
                 detail: "Cofre único de memória: agentes lembram tarefas, habilidades, regras e acessam a memória uns dos outros; você vê o grafo conectado na tela Cérebro.",
                 cost: "Grátis · local · sem chave · só o diretório",
                 preset: .obsidianBrain, marker: "obsidian://"),
            Item(id: "flow", icon: "wand.and.stars", title: "Flow · Gerar imagem e vídeo",
                 detail: "Google Flow como API nossa: o agente chama flow_gerar e o app executa na aba autorizada, salvando no Drive.",
                 cost: "Usa sua conta do Flow · sem chave",
                 preset: .flowGoogle, marker: "flow.google.com"),
            Item(id: "kokoro", icon: "waveform", title: "Kokoro · Narração local rápida",
                 detail: "Narração pt-BR leve e rápida no seu Mac (pm_alex, pm_santa, pf_dora). API de áudio própria: ativa, é a principal; inativa, só pelo nome.",
                 cost: "Grátis · Apache-2.0 · sem chave",
                 preset: .kokoroLocal, marker: "127.0.0.1:8810"),
            Item(id: "vox", icon: "waveform", title: "VoxCPM2 · Narração local",
                 detail: "Narração em português de alta qualidade no seu Mac, com clonagem. API de áudio própria: ativa, é a principal; inativa, só pelo nome.",
                 cost: "Grátis · Apache-2.0 · sem chave",
                 preset: .voxCPM2Local, marker: "127.0.0.1:8809"),
            Item(id: "hf", icon: "film.stack.fill", title: "HyperFrames · HeyGen",
                 detail: "Renderiza vídeo a partir de HTML/CSS/JS. Local é grátis; a nuvem usa sua chave HeyGen.",
                 cost: "Local grátis · nuvem com créditos",
                 preset: .hyperFramesHeyGen, marker: "api.heygen.com",
                 keyURL: "https://app.heygen.com/developers/api", keyLabel: "Pegar chave"),
            Item(id: "yt", icon: "play.rectangle.fill", title: "YouTube · Publicar vídeo",
                 detail: "Publica vídeo no canal com título e descrição pela API oficial do Google.",
                 cost: "Grátis · autorização OAuth uma vez",
                 preset: .youtubePublish, marker: "googleapis.com",
                 keyURL: "https://console.cloud.google.com/apis/credentials", keyLabel: "Pegar credencial"),
            Item(id: "ig", icon: "camera.fill", title: "Instagram · Publicar",
                 detail: "Publica foto, Reels e Stories em conta profissional pela API oficial da Meta.",
                 cost: "Grátis · autorização OAuth uma vez",
                 preset: .instagramPublish, marker: "graph.instagram.com",
                 keyURL: "https://developers.facebook.com/apps/", keyLabel: "Criar app / token"),
            Item(id: "px", icon: "photo.on.rectangle.angled", title: "Pexels · Fotos e vídeos",
                 detail: "Banco de fotos e vídeos gratuitos para a etapa de mídia dos vídeos.",
                 cost: "Grátis · chave gratuita",
                 preset: .pexelsMedia, marker: "api.pexels.com",
                 keyURL: "https://www.pexels.com/api/", keyLabel: "Pegar chave"),
            Item(id: "ov", icon: "music.note", title: "Openverse · Música gratuita",
                 detail: "Música de fundo com licença aberta para usar nos vídeos do canal.",
                 cost: "Grátis · CC0/CC BY · sem chave",
                 preset: .openverseMusic, marker: "api.openverse.org"),
            Item(id: "ff", icon: "scissors", title: "FFmpeg · Edição de vídeo",
                 detail: "Corte e montagem final: cenas com tempos, narração e música viram MP4 no Drive, sem o agente inventar comando.",
                 cost: "Grátis · local · sem chave",
                 preset: .ffmpegEdit, marker: "ffmpeg.org"),
            Item(id: "tg", icon: "paperplane.fill", title: "Telegram · Canal com o Diretor",
                 detail: "A CEO manda relatório e pergunta para você no Telegram; sua resposta volta como instrução para a empresa.",
                 cost: "Grátis · token do bot no cofre",
                 preset: .telegramDirector, marker: "api.telegram.org",
                 keyURL: "https://t.me/BotFather", keyLabel: "Criar bot / token"),
            Item(id: "vs", icon: "person.wave.2.fill", title: "VoiceStudio · Voz local",
                 detail: "Clonagem e design de voz no seu Mac. AVISO: NÃO COMERCIAL (CC-BY-NC). API de áudio própria: ativa, é a principal; inativa, só pelo nome.",
                 cost: "Grátis · não comercial · sem chave",
                 preset: .voiceStudio, marker: "localhost:3900"),
            Item(id: "vsg", icon: "person.wave.2", title: "VoiceStudio GGUF · Voz leve",
                 detail: "Variante quantizada leve para o Mac M3 8 GB. AVISO: NÃO COMERCIAL (CC-BY-NC). API de áudio própria: ativa, é a principal; inativa, só pelo nome.",
                 cost: "Grátis · não comercial · sem chave",
                 preset: .voiceStudioGGUF, marker: "127.0.0.1:3900"),
            Item(id: "mac", icon: "speaker.wave.2", title: "Voz do Mac · Narração do sistema",
                 detail: "Voz pt-BR do próprio Mac, sem serviço. API de áudio própria: ativa, é a principal; inativa, só pelo nome — nunca reserva de outro motor.",
                 cost: "Grátis · local · sem chave",
                 preset: .macVoice, marker: "macos://"),
            Item(id: "sa", icon: "music.quarternote.3", title: "Stable Audio · Gerar música",
                 detail: "Constrói música de fundo por IA a partir de um tema descrito pelo agente.",
                 cost: "25 créditos grátis · depois pago",
                 preset: .stableAudioMusic, marker: "api.stability.ai",
                 keyURL: "https://platform.stability.ai/account/keys", keyLabel: "Pegar chave"),
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                AppPanelHeader(icon: "books.vertical.fill",
                               title: "Biblioteca de APIs",
                               subtitle: "Escolha uma opção sugerida para adicionar")
                    .fixedSize(horizontal: true, vertical: false)
                Spacer()
                Button { onPick(nil) } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(Theme.muted)
            }
            ThinScrollView {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10),
                                    GridItem(.flexible(), spacing: 10)],
                          spacing: 10) {
                    ForEach(items) { item in
                        let added = store.apis.contains {
                            $0.baseURL.contains(item.marker)
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 8) {
                                Image(systemName: item.icon)
                                    .foregroundStyle(Theme.accent)
                                Text(item.title)
                                    .font(.system(size: 13, weight: .bold))
                                    .lineLimit(2).truncationMode(.tail)
                                Spacer(minLength: 4)
                                if added {
                                    Text("adicionada")
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundStyle(Color(hex: 0x7CD6BD))
                                }
                            }
                            Text(item.detail)
                                .font(.system(size: 11))
                                .foregroundStyle(Theme.muted)
                                .fixedSize(horizontal: false, vertical: true)
                            Text(item.cost)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(Theme.accent)
                            HStack(spacing: 8) {
                                Button {
                                    onPick(item.preset)
                                } label: {
                                    Label(added ? "Adicionar outra" : "Adicionar",
                                          systemImage: "plus.circle.fill")
                                        .lineLimit(1)
                                }
                                .buttonStyle(ChromeButton(primary: !added))
                            }
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.panelLight,
                                    in: RoundedRectangle(cornerRadius: 12))
                    }
                }
            }
        }
        .padding(22)
        .frame(width: 680, height: 560)
        .appPanel()
        .foregroundStyle(Theme.text)
    }
}

struct APIEditor: View {
    @ObservedObject var store: OfficeStore
    let api: ExternalAPIConfig?
    var isPreset: Bool = false
    var onClose: () -> Void

    @State private var name: String
    @State private var apiDescription: String
    @State private var baseURL: String
    @State private var authType: APIAuthType
    @State private var headerName: String
    @State private var queryParam: String
    @State private var isEnabled: Bool
    @State private var linkedAgentIDs: Set<UUID>
    @State private var apiKey = ""
    @State private var clearKey = false
    @State private var hasSavedKey = false
    @State private var testResult = ""
    @State private var testing = false
    @State private var showingAPIInfo = false
    @State private var brainHealthLabel = ""

    /// Obsidian/Cérebro não é API de rede: editor próprio, só
    /// o diretório do cofre. Nada de URL, autenticação, chave,
    /// OAuth ou teste de conexão genérico nesta tela.
    private var isObsidianBrain: Bool { baseURL.contains("obsidian://") }

    /// (i) informativo: processo de uso curto e objetivo.
    /// Padrão para toda API, inclusive as novas.
    private var apiInfoText: String {
        let url = baseURL.lowercased()
        let specific: String
        if url.contains("flow.google.com") {
            specific = "Gera imagem/vídeo no Google Flow. Requer a aba do Flow aberta e autorizada para o agente (Leitura e ação); o agente chama flow_gerar e o arquivo cai no Drive."
        } else if url.contains("8810") {
            specific = "Kokoro, API de áudio própria. Sem chave; o serviço sobe sozinho. Ativa, é a principal (pedido sem nome usa ela); inativa, só quando o pedido nomeia Kokoro."
        } else if url.contains("8809") {
            specific = "VoxCPM2, API de áudio própria (lento neste Mac). Sem chave. Ativa, é a principal (pedido sem nome usa ela); inativa, só quando o pedido nomeia VoxCPM2."
        } else if url.contains("3900") {
            specific = "VoiceStudio/GGUF, API de áudio própria: requer o app aberto com o modelo carregado. Não comercial (CC-BY-NC). Ativa, é a principal (pedido sem nome usa ela); inativa, só quando o pedido nomeia este motor."
        } else if url.contains("macos://") {
            specific = "Voz do Mac, API de áudio própria: voz pt-BR do sistema, sem serviço nem chave. Ativa, é a principal (pedido sem nome usa ela); inativa, só quando o pedido diz voz do Mac. Nunca entra como reserva de outro motor."
        } else if url.contains("heygen") {
            specific = "HyperFrames: vídeo a partir de HTML. Local é grátis sem chave; nuvem usa a chave HeyGen colada abaixo."
        } else if url.contains("googleapis") {
            specific = "Publica no YouTube com OAuth uma vez: crie a credencial nos links, cole o JSON/token no campo de chave e peça a publicação ao agente."
        } else if url.contains("instagram") || url.contains("facebook") {
            specific = "Publica no Instagram profissional com OAuth uma vez: crie o app nos links, pegue o token e cole no campo de chave."
        } else if url.contains("telegram") {
            specific = "Telegram da CEO: crie o bot no @BotFather, cole o token no campo de chave e mande /start ao bot uma vez."
        } else if url.contains("pexels") {
            specific = "Fotos/vídeos gratuitos: pegue a chave grátis nos links, cole abaixo e o agente busca mídia para os vídeos."
        } else if url.contains("openverse") {
            specific = "Música gratuita de licença aberta, sem chave. O agente busca e baixa para o Drive."
        } else if url.contains("stability") {
            specific = "Gera música (créditos). Pegue a chave nos links e cole no campo de chave."
        } else if url.contains("obsidian://") {
            specific = "Você só aponta o diretório do cofre (ou aceita o padrão). Os agentes lembram tarefas, habilidades e regras e acessam a memória uns dos outros; o botão Cérebro abre o grafo no Obsidian de verdade; sem Obsidian instalado, mostra a reserva interna. Sem chave."
        } else if url.contains("ffmpeg") || name.lowercased().contains("ffmpeg") {
            specific = "Edição de vídeo local: o agente manda cenas/tempos/narração e o MP4 pronto cai no Drive. Sem chave."
        } else {
            specific = "API externa reutilizável pelos agentes vinculados."
        }
        if isObsidianBrain { return specific }
        return specific + "\n1. Se pedir chave/token, pegue nos links oficiais desta tela. 2. Cole no campo de chave (fica no cofre, nunca vai ao modelo). 3. Marque os agentes vinculados. 4. Salve. 5. Peça a tarefa ao agente — ele usa a API sozinho."
    }
    private let draftID: UUID

    init(store: OfficeStore, api: ExternalAPIConfig?, isPreset: Bool = false, onClose: @escaping () -> Void) {
        self.store = store
        self.api = api
        self.isPreset = isPreset
        self.onClose = onClose
        self.draftID = api?.id ?? UUID()
        _name = State(initialValue: api?.name ?? "")
        _apiDescription = State(initialValue: api?.apiDescription ?? "")
        _baseURL = State(initialValue: api?.baseURL ?? "https://")
        _authType = State(initialValue: api?.authType ?? .bearer)
        _headerName = State(initialValue: api?.headerName ?? "X-API-Key")
        _queryParam = State(initialValue: api?.queryParam ?? "api_key")
        _isEnabled = State(initialValue: api?.isEnabled ?? true)
        _linkedAgentIDs = State(initialValue: api.map { existing in
            Set(store.actors.filter { $0.agent.apiIDs.contains(existing.id) }.map(\.id))
        } ?? [])
    }

    private var draft: ExternalAPIConfig {
        ExternalAPIConfig(id: draftID,
                          name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                          apiDescription: apiDescription.trimmingCharacters(in: .whitespacesAndNewlines),
                          baseURL: baseURL.trimmingCharacters(in: .whitespacesAndNewlines),
                          authType: authType,
                          headerName: headerName.trimmingCharacters(in: .whitespacesAndNewlines),
                          queryParam: queryParam.trimmingCharacters(in: .whitespacesAndNewlines),
                          isEnabled: isEnabled)
    }
    private var canSave: Bool { !draft.name.isEmpty && !draft.baseURL.isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            AppPanelHeader(icon: isObsidianBrain ? "brain.head.profile" : "key.fill",
                           title: (api == nil || isPreset) ? "Adicionar API" : "Editar API",
                           subtitle: isObsidianBrain
                               ? "Cérebro da empresa — só o diretório do cofre"
                               : "API externa reutilizável, vinculável aos agentes",
                           onClose: onClose)
                .padding(.horizontal, 24).padding(.top, 20).padding(.bottom, 12)
            ThinScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 6) {
                        Text("Como usar esta API")
                            .font(.system(size: 12, weight: .semibold))
                        Button { showingAPIInfo.toggle() } label: {
                            Image(systemName: "info.circle")
                                .font(.system(size: 14))
                        }
                        .buttonStyle(.plain).foregroundStyle(Theme.accent)
                        .help("Explicação curta do processo de uso")
                        Spacer()
                    }
                    if showingAPIInfo {
                        Text(apiInfoText)
                            .font(.system(size: 11)).foregroundStyle(Theme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Theme.panelLight, in: RoundedRectangle(cornerRadius: 9))
                    }
                    if isObsidianBrain {
                        Text("Memória da empresa num cofre local: agentes lembram tarefas, habilidades e regras e acessam a memória uns dos outros. Você vê tudo conectado na tela Cérebro.")
                            .font(.system(size: 12)).foregroundStyle(Theme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        field("Nome") {
                            TextField("ex.: Clima, CRM, Estoque…", text: $name).textFieldStyle(AppTextFieldStyle())
                        }
                        field("Descrição — o que a API faz (o agente lê isto)") {
                            MultilineTextField(placeholder: "ex.: Consulta previsão do tempo por cidade",
                                               text: $apiDescription, minLines: 2, maxLines: 4)
                        }
                    }
                    if !isObsidianBrain,
                       let links = ExternalAPIConfig.helpLinks(forBaseURL: baseURL) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("CONECTAR — LINKS OFICIAIS").font(.system(size: 10, weight: .bold, design: .monospaced))
                                .foregroundStyle(Theme.muted)
                            ForEach(links, id: \.url) { link in
                                Button {
                                    if let url = URL(string: link.url) {
                                        NSWorkspace.shared.open(url)
                                    }
                                } label: {
                                    Label(link.label, systemImage: "key.fill")
                                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                                }
                                .buttonStyle(ChromeButton())
                                .help("Abre a página oficial — pegue a chave/token e cole no campo de chave abaixo")
                            }
                            Text("Não é id e senha: as plataformas oficiais pedem autorização uma vez (OAuth) e entregam um token. Cole o token no campo de chave abaixo; ele fica no cofre do app e nunca vai ao modelo.")
                                .font(.system(size: 11)).foregroundStyle(Theme.muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if isObsidianBrain {
                        field("Diretório do cofre") {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(store.brainVaultPathDisplay)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(Theme.muted)
                                    .lineLimit(2).truncationMode(.middle)
                                HStack(spacing: 8) {
                                    Button("Escolher diretório…") {
                                        let panel = NSOpenPanel()
                                        panel.canChooseDirectories = true
                                        panel.canChooseFiles = false
                                        panel.canCreateDirectories = true
                                        panel.prompt = "Usar este diretório"
                                        if panel.runModal() == .OK,
                                           let url = panel.url {
                                            store.setBrainVaultPath(url.path)
                                            brainHealthLabel = store.brainHealth().label
                                        }
                                    }
                                    .buttonStyle(ChromeButton())
                                    Button("Abrir Cérebro") {
                                        if !store.openBrainInObsidian() {
                                            store.brainPanelVisible = true
                                        }
                                    }
                                    .buttonStyle(ChromeButton())
                                    Button("Abrir no Obsidian") {
                                        store.openBrainInObsidian()
                                    }
                                    .buttonStyle(ChromeButton())
                                }
                                Text("Sem escolher, o cofre nasce em Cerebro/ dentro do Drive desta empresa. Um cofre por empresa; nada de chave.")
                                    .font(.system(size: 11))
                                    .foregroundStyle(Theme.muted)
                                Label("Saúde do cofre: \(brainHealthLabel)",
                                      systemImage: "checkmark.circle.fill")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(Theme.accent)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    if !isObsidianBrain {
                    field("URL base / endpoint") {
                        TextField("https://api.exemplo.com/v1", text: $baseURL).textFieldStyle(AppTextFieldStyle())
                    }
                    field("Autenticação") {
                        Picker("Autenticação", selection: $authType) {
                            ForEach(APIAuthType.allCases) { type in
                                Text(type.rawValue).tag(type)
                            }
                        }
                        .labelsHidden().pickerStyle(.menu).frame(width: 260)
                    }
                    if authType == .header {
                        field("Nome do header") {
                            TextField("X-API-Key", text: $headerName).textFieldStyle(AppTextFieldStyle())
                        }
                    }
                    if authType == .query {
                        field("Nome do parâmetro na URL") {
                            TextField("api_key", text: $queryParam).textFieldStyle(AppTextFieldStyle())
                        }
                    }
                    if authType != .none {
                        field("Chave de API (cofre do app, sem senha do macOS)") {
                            SecureField(hasSavedKey && apiKey.isEmpty
                                        ? "Chave já salva — deixe vazio para manter"
                                        : "Cole a chave da API", text: $apiKey)
                                .textFieldStyle(AppTextFieldStyle())
                        }
                        if hasSavedKey {
                            Toggle("Apagar a chave salva ao salvar", isOn: $clearKey)
                                .font(.system(size: 12))
                        }
                    }
                    HStack(spacing: 10) {
                        Button(testing ? "Testando…" : "Testar conexão") {
                            testing = true
                            testResult = ""
                            let snapshot = draft
                            let key = apiKey
                            Task {
                                let result = await store.testAPIConnection(snapshot, typedKey: key)
                                await MainActor.run {
                                    testResult = result
                                    testing = false
                                }
                            }
                        }
                        .buttonStyle(ChromeButton())
                        .disabled(testing || draft.baseURL.isEmpty)
                        if !testResult.isEmpty {
                            Text(testResult).font(.system(size: 12)).foregroundStyle(Theme.muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    }
                    Toggle(draft.isNarrationAPI
                           ? "Áudio ativo principal (pedido sem nome usa este; ativar desativa os outros áudios, que seguem vinculados)"
                           : "API ativa", isOn: $isEnabled)
                        .font(.system(size: 13))
                        .fixedSize(horizontal: false, vertical: true)
                    Divider().overlay(Theme.line)
                    HStack {
                        Text("AGENTES VINCULADOS").font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundStyle(Theme.muted)
                        Spacer()
                        Button("Marcar todos") {
                            linkedAgentIDs = Set(store.actors.map(\.id))
                        }.buttonStyle(ChromeButton())
                        Button("Desmarcar todos") {
                            linkedAgentIDs = []
                        }.buttonStyle(ChromeButton())
                    }
                    ForEach(store.actors) { actor in
                        Toggle(actor.agent.name, isOn: Binding(
                            get: { linkedAgentIDs.contains(actor.id) },
                            set: { on in
                                if on { linkedAgentIDs.insert(actor.id) }
                                else { linkedAgentIDs.remove(actor.id) }
                            }))
                            .toggleStyle(.checkbox)
                            .font(.system(size: 13))
                    }
                    if store.actors.isEmpty {
                        Text("Nenhum agente no escritório ainda.").font(.system(size: 12)).foregroundStyle(Theme.muted)
                    }
                }
                .padding(.horizontal, 24).padding(.bottom, 18)
            }
            Divider()
            HStack {
                Button("Cancelar") { onClose() }.buttonStyle(ChromeButton())
                Spacer()
                Button((api == nil || isPreset) ? "Adicionar" : "Salvar") {
                    let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
                    if clearKey {
                        KeychainStore.delete(for: draftID)
                    } else if !key.isEmpty {
                        KeychainStore.save(key, for: draftID)
                    }
                    store.saveAPI(draft, linkedAgentIDs: linkedAgentIDs)
                    onClose()
                }
                .buttonStyle(ChromeButton(primary: true))
                .disabled(!canSave)
            }
            .padding(.horizontal, 24).padding(.vertical, 14)
        }
        .frame(width: 560, height: 640)
        .appPanel()
        .foregroundStyle(Theme.text)
        .onAppear {
            hasSavedKey = api != nil && KeychainStore.load(for: draftID) != nil
            if isObsidianBrain {
                brainHealthLabel = store.brainHealth().label
            }
        }
    }

    private func field<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.muted)
            content()
        }
    }
}

/// Tela Skills: cadastro de instruções reutilizáveis (estilo SKILL.md),
/// atribuíveis a agentes. As instruções das skills ativas atribuídas
/// entram no contexto do agente em tarefas, rotinas e pautas.
struct SkillListView: View {
    @ObservedObject var store: OfficeStore
    var onClose: () -> Void
    @State private var editorTarget: SkillEditorTarget?
    @State private var confirmDelete: AgentSkillConfig?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                AppPanelHeader(icon: "wand.and.stars", title: "Skills",
                               subtitle: "Instruções reutilizáveis dos agentes")
                Spacer()
                Button {
                    editorTarget = .new
                } label: { Label("Adicionar skill", systemImage: "plus.circle.fill") }
                    .buttonStyle(ChromeButton(primary: true))
                Button { onClose() } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(Theme.muted)
            }
            Text("Skills são instruções reutilizáveis — quando usar e como fazer. Atribua a agentes e as instruções das skills ativas entram no contexto deles ao executar tarefas, rotinas e participar de pautas.")
                .font(.system(size: 12)).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            ThinScrollView {
                VStack(spacing: 8) {
                    if store.skills.isEmpty {
                        Text("Nenhuma skill cadastrada. Toque em Adicionar skill para criar a primeira.")
                            .font(.system(size: 12)).foregroundStyle(Theme.muted)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    ForEach(store.skills) { skill in
                        HStack(spacing: 10) {
                            Image(systemName: "wand.and.stars").foregroundStyle(Theme.accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(skill.name).font(.system(size: 13, weight: .semibold))
                                Text(skill.summary.isEmpty ? skill.instructions : skill.summary)
                                    .font(.system(size: 11)).foregroundStyle(Theme.muted).lineLimit(1)
                                Text("atribuída a \(store.actors.filter { $0.agent.skillIDs.contains(skill.id) }.count) agente(s)")
                                    .font(.system(size: 10, design: .monospaced)).foregroundStyle(Theme.muted)
                            }
                            Spacer()
                            Toggle("", isOn: Binding(
                                get: { skill.isEnabled },
                                set: { store.setSkillEnabled(skill.id, enabled: $0) }))
                                .toggleStyle(.switch).tint(Theme.accent)
                                .labelsHidden()
                                .help(skill.isEnabled ? "Desativar skill" : "Ativar skill")
                            Button("Editar") {
                                editorTarget = .edit(skill)
                            }
                            .buttonStyle(ChromeButton())
                            Button { confirmDelete = skill } label: { Image(systemName: "trash") }
                                .buttonStyle(ChromeButton())
                                .help("Excluir skill")
                        }
                        .padding(10)
                        .background(Theme.panelLight, in: RoundedRectangle(cornerRadius: 10))
                        .opacity(skill.isEnabled ? 1 : 0.55)
                    }
                }
            }
        }
        .padding(22)
        .frame(width: 580, height: 520)
        .appPanel()
        .foregroundStyle(Theme.text)
        .sheet(item: $editorTarget) { target in
            SkillEditor(store: store, skill: target.skill) { editorTarget = nil }
        }
        .confirmationDialog("Excluir esta skill?", isPresented: Binding(
            get: { confirmDelete != nil },
            set: { if !$0 { confirmDelete = nil } }), titleVisibility: .visible) {
            if let skill = confirmDelete {
                Button("Excluir \(skill.name)", role: .destructive) {
                    store.removeSkill(skill.id)
                    confirmDelete = nil
                }
            }
            Button("Cancelar", role: .cancel) { confirmDelete = nil }
        } message: {
            Text("A skill será desatribuída de todos os agentes.")
        }
    }
}

struct SkillEditor: View {
    @ObservedObject var store: OfficeStore
    let skill: AgentSkillConfig?
    var onClose: () -> Void

    @State private var name: String
    @State private var summary: String
    @State private var instructions: String
    @State private var isEnabled: Bool
    @State private var assignedAgentIDs: Set<UUID>
    private let draftID: UUID

    init(store: OfficeStore, skill: AgentSkillConfig?, onClose: @escaping () -> Void) {
        self.store = store
        self.skill = skill
        self.onClose = onClose
        self.draftID = skill?.id ?? UUID()
        _name = State(initialValue: skill?.name ?? "")
        _summary = State(initialValue: skill?.summary ?? "")
        _instructions = State(initialValue: skill?.instructions ?? "")
        _isEnabled = State(initialValue: skill?.isEnabled ?? true)
        _assignedAgentIDs = State(initialValue: skill.map { existing in
            Set(store.actors.filter { $0.agent.skillIDs.contains(existing.id) }.map(\.id))
        } ?? [])
    }

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !instructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            AppPanelHeader(icon: "wand.and.stars",
                           title: skill == nil ? "Adicionar skill" : "Editar skill",
                           subtitle: "Instruções reutilizáveis para os agentes",
                           onClose: onClose)
                .padding(.horizontal, 24).padding(.top, 20).padding(.bottom, 12)
            ThinScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    field("Nome") {
                        TextField("ex.: Revisão de código, Atendimento…", text: $name)
                            .textFieldStyle(AppTextFieldStyle())
                    }
                    field("Descrição curta") {
                        TextField("ex.: Como revisar código antes de entregar", text: $summary)
                            .textFieldStyle(AppTextFieldStyle())
                    }
                    field("Instruções da skill (quando usar e como fazer, estilo SKILL.md)") {
                        MultilineTextField(placeholder: "Instruções da skill…",
                                           text: $instructions, minLines: 8, maxLines: 12,
                                           monospaced: true)
                    }
                    Toggle("Skill ativa", isOn: $isEnabled).font(.system(size: 13))
                    Divider().overlay(Theme.line)
                    Text("AGENTES COM ESTA SKILL").font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundStyle(Theme.muted)
                    ForEach(store.actors) { actor in
                        Toggle(actor.agent.name, isOn: Binding(
                            get: { assignedAgentIDs.contains(actor.id) },
                            set: { on in
                                if on { assignedAgentIDs.insert(actor.id) }
                                else { assignedAgentIDs.remove(actor.id) }
                            }))
                            .toggleStyle(.checkbox)
                            .font(.system(size: 13))
                    }
                    if store.actors.isEmpty {
                        Text("Nenhum agente no escritório ainda.").font(.system(size: 12)).foregroundStyle(Theme.muted)
                    }
                }
                .padding(.horizontal, 24).padding(.bottom, 18)
            }
            Divider()
            HStack {
                Button("Cancelar") { onClose() }.buttonStyle(ChromeButton())
                Spacer()
                Button(skill == nil ? "Adicionar" : "Salvar") {
                    let draft = AgentSkillConfig(
                        id: draftID,
                        name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                        summary: summary.trimmingCharacters(in: .whitespacesAndNewlines),
                        instructions: instructions.trimmingCharacters(in: .whitespacesAndNewlines),
                        isEnabled: isEnabled)
                    store.saveSkill(draft, assignedAgentIDs: assignedAgentIDs)
                    onClose()
                }
                .buttonStyle(ChromeButton(primary: true))
                .disabled(!canSave)
            }
            .padding(.horizontal, 24).padding(.vertical, 14)
        }
        .frame(width: 560, height: 640)
        .appPanel()
        .foregroundStyle(Theme.text)
    }

    private func field<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.muted)
            content()
        }
    }
}

/// Configuração da Sala do Fiscal: modelo LLM do Fiscal (mesmos provedores
/// e cadastro manual dos agentes, chave no cofre do app), frequência da ronda
/// e liga/desliga. Sem modelo ativo, o Fiscal não faz ronda.
/// Botão "Pegar chave": abre direto a página de chaves de API do provedor.
/// API compatível manual abre o endpoint digitado, se for URL válida.
/// Ollama/simulado não precisam de chave: sem botão.
struct PegarChaveButton: View {
    let provider: ModelProvider
    let endpoint: String
    private var url: URL? {
        if let fixed = provider.apiKeyURL { return fixed }
        if provider == .openAICompatible {
            let value = endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
            if let url = URL(string: value), url.scheme == "https" || url.scheme == "http" {
                return url
            }
        }
        return nil
    }
    var body: some View {
        if let url {
            Link(destination: url) {
                Label("Pegar chave", systemImage: "key.fill")
            }
            .help("Abrir a página de chaves de API do provedor no navegador")
        }
    }
}

struct FiscalEditor: View {
    let config: FiscalConfig
    var ownerName: String = "Fiscal"
    var title: String = "Sala do Fiscal"
    var subtitle: String = "O Fiscal é rotina do sistema, sem IA: testa os modelos e a cota automaticamente, visita os agentes e confere as atividades previstas, no período definido ou na hora pelo teste manual."
    let onSave: (FiscalConfig) -> Void
    let onCancel: () -> Void
    var onTestNow: (() -> Void)? = nil

    @State private var models: [AgentModelConfig]
    @State private var activeModelID: UUID?
    @State private var isEnabled: Bool
    @State private var intervalChoice: Int
    @State private var customInterval: String

    @State private var newProvider: ModelProvider = .openAI
    @State private var newDisplayName = ""
    @State private var newModelID = ""
    @State private var newEndpoint = ModelProvider.openAI.defaultEndpoint
    @State private var newAPIKey = ""
    @State private var activateOnAdd = true
    @State private var pendingKeys: [UUID: String] = [:]
    @State private var removedModelIDs: [UUID] = []
    @State private var ollamaModels: [String] = []
    @State private var discoveryMessage = ""
    @State private var discovering = false
    @State private var catalogModels: [String] = []
    @State private var catalogMessage = ""
    @State private var fetchingCatalog = false

    init(config: FiscalConfig, ownerName: String = "Fiscal",
         title: String = "Sala do Fiscal",
         subtitle: String = "O Fiscal é rotina do sistema, sem IA: testa os modelos e a cota automaticamente, visita os agentes e confere as atividades previstas, no período definido ou na hora pelo teste manual.",
         onTestNow: (() -> Void)? = nil,
         onSave: @escaping (FiscalConfig) -> Void,
         onCancel: @escaping () -> Void) {
        self.config = config; self.ownerName = ownerName
        self.title = title; self.subtitle = subtitle
        self.onSave = onSave; self.onCancel = onCancel
        self.onTestNow = onTestNow
        _models = State(initialValue: config.models)
        _activeModelID = State(initialValue: config.activeModelID)
        _isEnabled = State(initialValue: config.isEnabled)
        let known = [0, 5, 15, 30, 60, 120]
        _intervalChoice = State(initialValue: known.contains(config.intervalMinutes)
                                ? config.intervalMinutes : -1)
        _customInterval = State(initialValue: known.contains(config.intervalMinutes)
                                ? "45" : "\(config.intervalMinutes)")
    }

    private var cleanModelID: String { newModelID.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            AppPanelHeader(icon: ownerName == "Fiscal" ? "checkmark.shield.fill" : "server.rack",
                           title: title, subtitle: subtitle, onClose: onCancel)
                .padding(.horizontal, 24).padding(.top, 20).padding(.bottom, 12)
            ThinScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    scheduleSection.appCard()
                    // Fiscal e TI são rotina do sistema, sem IA:
                    // sem seção de modelo para configurar.
                }
                .padding(.horizontal, 24).padding(.bottom, 18)
            }
            Divider()
            HStack {
                Spacer()
                Button("Cancelar", action: onCancel).buttonStyle(ChromeButton()).keyboardShortcut(.cancelAction)
                Button("Salvar configuração") { save() }.buttonStyle(ChromeButton(primary: true)).keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 24).padding(.vertical, 14)
        }
        .frame(width: 560, height: 680)
        .appPanel()
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text).font(.system(size: 13, weight: .bold))
    }

    private func fieldLabel(_ text: String) -> some View {
        Text(text).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.muted)
    }

    private var scheduleSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle(ownerName == "Fiscal" ? "Ronda de fiscalização" : "Verificação automática")
            Toggle(ownerName == "Fiscal" ? "Fiscalização automática ligada" : "Verificação automática ligada", isOn: $isEnabled)
                .font(.system(size: 13))
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    fieldLabel("Frequência da ronda")
                    Picker("Frequência", selection: $intervalChoice) {
                        Text("Desligada (só manual)").tag(0)
                        Text("A cada 5 minutos").tag(5)
                        Text("A cada 15 minutos").tag(15)
                        Text("A cada 30 minutos").tag(30)
                        Text("A cada 60 minutos").tag(60)
                        Text("A cada 2 horas").tag(120)
                        Text("Personalizado…").tag(-1)
                    }
                    .labelsHidden().pickerStyle(.menu).frame(width: 230)
                    .disabled(!isEnabled)
                }
                if intervalChoice == -1 {
                    VStack(alignment: .leading, spacing: 5) {
                        fieldLabel("Intervalo (minutos)")
                        TextField("45", text: $customInterval)
                            .textFieldStyle(AppTextFieldStyle()).frame(width: 90)
                            .disabled(!isEnabled)
                    }
                }
            }
            Text(ownerName == "Fiscal" ? "O Fiscal é rotina do sistema, sem IA: testa modelos e cota e faz a ronda sem gastar token, no período definido ou na hora pelo teste manual." : "O TI é rotina do sistema, sem IA: testa APIs e Skills sem gastar token, no período definido ou na hora pelo teste manual.")
                .font(.system(size: 12)).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            if let onTestNow {
                Button {
                    save()
                    onTestNow()
                } label: {
                    Label(ownerName == "Fiscal" ? "Testar agora (ronda + modelos)" : "Testar agora (APIs e Skills)",
                          systemImage: "stethoscope")
                }
                .buttonStyle(ChromeButton(primary: true))
            }
        }
    }

    private var modelsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Modelos do \(ownerName)")
            if models.isEmpty {
                Text("Nenhum modelo cadastrado. Adicione um modelo abaixo — web ou local — e ative para o \(ownerName) usar. Sem modelo, o relatório é factual.")
                    .font(.system(size: 12)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(models) { model in
                HStack(spacing: 10) {
                    Image(systemName: model.provider == .ollama ? "desktopcomputer" : "globe")
                        .foregroundStyle(Theme.muted)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.displayName).font(.system(size: 13, weight: .semibold))
                        Text("\(model.provider.rawValue) · \(model.modelID)")
                            .font(.system(size: 11)).foregroundStyle(Theme.muted).lineLimit(1)
                    }
                    Spacer()
                    if activeModelID == model.id {
                        Text("ATIVO")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(Color.green.opacity(0.25), in: Capsule())
                    } else {
                        Button("Ativar") { activeModelID = model.id }
                    }
                    Button {
                        models.removeAll { $0.id == model.id }
                        removedModelIDs.append(model.id)
                        pendingKeys[model.id] = nil
                        if activeModelID == model.id { activeModelID = nil }
                    } label: { Image(systemName: "trash") }
                    .help("Remover este modelo do \(ownerName)")
                }
                .padding(10)
                .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 9))
            }
            if activeModelID != nil {
                Button("Desativar modelo") { activeModelID = nil }
                    .font(.system(size: 12))
            }
        }
    }

    private var addModelSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Adicionar modelo manualmente")
            Text("Mesmos provedores dos agentes, incluindo NVIDIA NIM, Ollama local e simulado. A chave fica no cofre do app (Application Support, só do seu usuário), sem senha do macOS.")
                .font(.system(size: 12)).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    fieldLabel("Provedor")
                    Picker("Provedor", selection: $newProvider) {
                        ForEach(ModelProvider.allCases) { provider in
                            Text(provider.rawValue).tag(provider)
                        }
                    }
                    .labelsHidden().pickerStyle(.menu).frame(width: 230)
                    .onChange(of: newProvider) { _, provider in
                        newEndpoint = provider.defaultEndpoint
                        ollamaModels = []
                        discoveryMessage = ""
                        catalogModels = []
                        catalogMessage = ""
                    }
                }
                VStack(alignment: .leading, spacing: 5) {
                    fieldLabel("Nome de exibição (opcional)")
                    TextField("ex.: \(ownerName) GPT", text: $newDisplayName).textFieldStyle(AppTextFieldStyle())
                }
            }
            VStack(alignment: .leading, spacing: 5) {
                fieldLabel("ID do modelo")
                TextField(newProvider.modelIDHint, text: $newModelID).textFieldStyle(AppTextFieldStyle())
            }
            if !newProvider.suggestedModelIDs.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    fieldLabel("Modelos sugeridos (toque para usar, ou digite o ID manualmente)")
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(newProvider.suggestedModelIDs, id: \.self) { model in
                                Button(model) { newModelID = model }
                                    .font(.system(size: 11, design: .monospaced))
                            }
                        }
                    }
                }
            }
            if newProvider == .nvidiaNIM {
                HStack(spacing: 10) {
                    Button(fetchingCatalog ? "Buscando…" : "Buscar modelos no catálogo NVIDIA NIM") {
                        fetchCatalog()
                    }
                    .disabled(fetchingCatalog)
                    if !catalogMessage.isEmpty {
                        Text(catalogMessage).font(.system(size: 11)).foregroundStyle(Theme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if !catalogModels.isEmpty {
                    ThinScrollView {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(catalogModels, id: \.self) { model in
                                Button(model) { newModelID = model }
                                    .font(.system(size: 11, design: .monospaced))
                                    .buttonStyle(.plain)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(height: 120)
                }
            }
            if newProvider == .ollama {
                HStack(spacing: 10) {
                    Button(discovering ? "Buscando…" : "Buscar modelos instalados no Ollama") {
                        discoverOllama()
                    }
                    .disabled(discovering)
                    if !discoveryMessage.isEmpty {
                        Text(discoveryMessage).font(.system(size: 11)).foregroundStyle(Theme.muted)
                    }
                }
                if !ollamaModels.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(ollamaModels, id: \.self) { model in
                                Button(model) { newModelID = model }
                                    .font(.system(size: 11, design: .monospaced))
                            }
                        }
                    }
                }
            }
            if newProvider != .simulated {
                VStack(alignment: .leading, spacing: 5) {
                    fieldLabel("Endpoint")
                    TextField("URL base do provedor", text: $newEndpoint).textFieldStyle(AppTextFieldStyle())
                    if newProvider == .alibabaQwen {
                        Text("A chave da Alibaba é vinculada à região: Internacional (Singapore) dashscope-intl, EUA dashscope-us, China dashscope — troque o endpoint se a sua chave for de outra região.")
                            .font(.system(size: 11)).foregroundStyle(Theme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            if newProvider.needsAPIKey {
                VStack(alignment: .leading, spacing: 5) {
                    fieldLabel("Chave de API")
                    HStack(spacing: 8) {
                        SecureField("Cole a chave do provedor", text: $newAPIKey).textFieldStyle(AppTextFieldStyle())
                        PegarChaveButton(provider: newProvider, endpoint: newEndpoint)
                    }
                }
            }
            HStack(spacing: 14) {
                Toggle("Ativar para o \(ownerName) ao adicionar", isOn: $activateOnAdd)
                    .font(.system(size: 12))
                Spacer()
                Button("Adicionar modelo") { addModel() }
                    .disabled(newProvider != .simulated && cleanModelID.isEmpty)
            }
        }
        .padding(14)
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 11))
    }

    private func addModel() {
        let display = newDisplayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let model = AgentModelConfig(
            displayName: display.isEmpty ? (newProvider == .simulated ? "Simulado" : cleanModelID) : display,
            provider: newProvider,
            modelID: newProvider == .simulated ? "simulado" : cleanModelID,
            endpoint: newEndpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        models.append(model)
        let key = newAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !key.isEmpty { pendingKeys[model.id] = key }
        if activateOnAdd { activeModelID = model.id }
        newDisplayName = ""; newModelID = ""; newAPIKey = ""
    }

    private func discoverOllama() {
        discovering = true
        discoveryMessage = ""
        let endpoint = newEndpoint
        Task {
            do {
                let found = try await ModelClient.ollamaModels(endpoint: endpoint)
                await MainActor.run {
                    ollamaModels = found
                    discovering = false
                    discoveryMessage = found.isEmpty ? "Ollama respondeu, mas sem modelos instalados." : "\(found.count) modelo(s) encontrado(s). Toque para usar."
                }
            } catch {
                await MainActor.run {
                    discovering = false
                    discoveryMessage = "Não consegui falar com o Ollama em \(endpoint). Ele está aberto?"
                }
            }
        }
    }

    private func fetchCatalog() {
        fetchingCatalog = true
        catalogMessage = ""
        let endpoint = newEndpoint
        let key = newAPIKey
        Task {
            do {
                let found = try await ModelClient.catalogModels(endpoint: endpoint, apiKey: key)
                await MainActor.run {
                    catalogModels = found
                    fetchingCatalog = false
                    catalogMessage = found.isEmpty ? "Catálogo vazio." : "\(found.count) modelo(s). Toque para usar."
                }
            } catch {
                await MainActor.run {
                    fetchingCatalog = false
                    catalogMessage = "Não consegui buscar o catálogo. Confira a chave de API abaixo e tente de novo — ou digite o ID manualmente."
                }
            }
        }
    }

    private func save() {
        var result = config
        result.models = models
        result.activeModelID = activeModelID
        result.isEnabled = isEnabled
        result.intervalMinutes = intervalChoice == -1
            ? max(1, Int(customInterval.trimmingCharacters(in: .whitespaces)) ?? 45)
            : intervalChoice
        for (modelID, key) in pendingKeys {
            KeychainStore.save(key, for: modelID)
        }
        for modelID in removedModelIDs where !models.contains(where: { $0.id == modelID }) {
            KeychainStore.delete(for: modelID)
        }
        onSave(result)
    }
}


/// Alvos das folhas de edição: a folha abre pelo item, então o
/// formulário nasce já preenchido no primeiro clique (antes, com
/// isPresented + estado separado, abria vazio e só o segundo clique
/// mostrava as configurações).
private enum AgentEditorTarget: Identifiable {
    case new
    case edit(Agent)
    var id: String {
        switch self {
        case .new: return "new-agent"
        case .edit(let agent): return "agent-\(agent.id.uuidString)"
        }
    }
    var agent: Agent? {
        if case .edit(let agent) = self { return agent }
        return nil
    }
}

private enum APIEditorTarget: Identifiable {
    case new
    case preset(ExternalAPIConfig)
    case edit(ExternalAPIConfig)
    var id: String {
        switch self {
        case .new: return "new-api"
        case .preset(let api): return "preset-\(api.id.uuidString)"
        case .edit(let api): return "api-\(api.id.uuidString)"
        }
    }
    var api: ExternalAPIConfig? {
        switch self {
        case .edit(let api), .preset(let api): return api
        case .new: return nil
        }
    }
    var isPreset: Bool {
        if case .preset = self { return true }
        return false
    }
}

private enum SkillEditorTarget: Identifiable {
    case new
    case edit(AgentSkillConfig)
    var id: String {
        switch self {
        case .new: return "new-skill"
        case .edit(let skill): return "skill-\(skill.id.uuidString)"
        }
    }
    var skill: AgentSkillConfig? {
        if case .edit(let skill) = self { return skill }
        return nil
    }
}

/// Galeria de imagens geradas, telinha tipo sistema de arquivos:
/// pastas por projeto; dentro, imagens da mais recente para a mais
/// antiga com miniatura; clicar mostra a imagem grande com os dados.
struct ImagesGalleryView: View {
    @ObservedObject var store: OfficeStore
    var onClose: () -> Void
    @State private var openProject: String?
    @State private var selectedImage: GeneratedImage?
    @State private var confirmDelete: GeneratedImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                if openProject != nil {
                    Button {
                        openProject = nil
                        selectedImage = nil
                    } label: { Label("Projetos", systemImage: "chevron.left") }
                        .buttonStyle(ChromeButton())
                }
                Label(openProject ?? "Imagens por projeto",
                      systemImage: openProject == nil ? "photo.on.rectangle.angled" : "folder.fill")
                    .font(.system(size: 18, weight: .bold, design: .rounded))
                Spacer()
                Button {
                    NSWorkspace.shared.open(OfficeStore.imagesRootURL)
                } label: { Label("Abrir no Finder", systemImage: "folder") }
                    .buttonStyle(ChromeButton())
                    .help("Abrir ~/Pictures/OfficeAgents no Finder")
                Button { onClose() } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(Theme.muted)
            }
            if let selectedImage {
                imageDetail(selectedImage)
            } else if let openProject {
                projectGrid(openProject)
            } else {
                projectList
            }
        }
        .padding(22)
        .frame(width: 720, height: 560)
        .background(Theme.panel)
        .foregroundStyle(Theme.text)
        .confirmationDialog("Excluir esta imagem?",
                            isPresented: Binding(
                                get: { confirmDelete != nil },
                                set: { if !$0 { confirmDelete = nil } }),
                            titleVisibility: .visible) {
            if let image = confirmDelete {
                Button("Excluir \(image.fileName)", role: .destructive) {
                    store.deleteGeneratedImage(image)
                    if selectedImage?.id == image.id { selectedImage = nil }
                    confirmDelete = nil
                }
            }
            Button("Cancelar", role: .cancel) { confirmDelete = nil }
        } message: {
            Text("O arquivo vai para a Lixeira.")
        }
    }

    @ViewBuilder
    private var projectList: some View {
        if store.imageProjects.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Nenhuma imagem ainda.")
                    .font(.system(size: 14, weight: .semibold))
                Text("Cadastre um modelo de imagem para um agente (configurações dele, tipo Imagem), ative e dê uma tarefa de gerar imagem. Ela é salva em ~/Pictures/OfficeAgents/<projeto>/ e aparece aqui, na pasta do projeto.")
                    .font(.system(size: 12)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
        } else {
            ThinScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 14)],
                          alignment: .leading, spacing: 14) {
                    ForEach(store.imageProjects, id: \.name) { project in
                        Button {
                            openProject = project.name
                        } label: {
                            VStack(spacing: 6) {
                                Image(systemName: "folder.fill")
                                    .font(.system(size: 52))
                                    .foregroundStyle(Color(hex: 0xE8C15A))
                                Text(project.name)
                                    .font(.system(size: 13, weight: .semibold))
                                    .lineLimit(2).multilineTextAlignment(.center)
                                Text("\(project.images.count) imagem(ns)")
                                    .font(.system(size: 11)).foregroundStyle(Theme.muted)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(14)
                            .background(Theme.panelLight,
                                        in: RoundedRectangle(cornerRadius: 12))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func projectGrid(_ project: String) -> some View {
        let images = store.imageProjects.first { $0.name == project }?.images ?? []
        if images.isEmpty {
            Text("Pasta vazia.").font(.system(size: 12)).foregroundStyle(Theme.muted)
            Spacer()
        } else {
            ThinScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 14)],
                          alignment: .leading, spacing: 14) {
                    ForEach(images) { image in
                        Button {
                            selectedImage = image
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                thumbnail(image, height: 110)
                                Text(image.fileName)
                                    .font(.system(size: 11, weight: .medium))
                                    .lineLimit(1)
                                Text(image.createdAt.formatted(
                                    date: .abbreviated, time: .shortened))
                                    .font(.system(size: 10)).foregroundStyle(Theme.muted)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(8)
                            .background(Theme.panelLight,
                                        in: RoundedRectangle(cornerRadius: 12))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func imageDetail(_ image: GeneratedImage) -> some View {
        HStack(alignment: .top, spacing: 16) {
            thumbnail(image, height: 430)
                .frame(maxWidth: 440)
            VStack(alignment: .leading, spacing: 10) {
                Button {
                    selectedImage = nil
                } label: { Label("Voltar para a pasta", systemImage: "chevron.left") }
                    .buttonStyle(ChromeButton())
                detailRow("Arquivo", image.fileName)
                detailRow("Projeto", image.project)
                detailRow("Data", image.createdAt.formatted(
                    date: .abbreviated, time: .shortened))
                if !image.agentName.isEmpty {
                    detailRow("Agente", image.agentName)
                }
                if !image.modelName.isEmpty {
                    detailRow("Modelo", image.modelName)
                }
                if !image.prompt.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("PROMPT").font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundStyle(Theme.muted)
                        ThinScrollView {
                            Text(image.prompt).font(.system(size: 12))
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(maxHeight: 180)
                    }
                }
                Spacer()
                HStack(spacing: 8) {
                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting(
                            [store.imageURL(for: image)])
                    } label: { Label("Mostrar no Finder", systemImage: "folder") }
                        .buttonStyle(ChromeButton())
                    Button { confirmDelete = image } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(ChromeButton())
                    .help("Excluir imagem")
                }
            }
            .frame(width: 220)
        }
    }

    private func detailRow(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label.uppercased())
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundStyle(Theme.muted)
            Text(value).font(.system(size: 12, weight: .medium))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private func thumbnail(_ image: GeneratedImage, height: CGFloat) -> some View {
        if let nsImage = NSImage(contentsOf: store.imageURL(for: image)) {
            Image(nsImage: nsImage)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: .infinity, maxHeight: height)
                .clipShape(RoundedRectangle(cornerRadius: 8))
        } else {
            VStack(spacing: 6) {
                Image(systemName: "photo").font(.system(size: 28))
                Text("Arquivo não encontrado").font(.system(size: 11))
            }
            .foregroundStyle(Theme.muted)
            .frame(maxWidth: .infinity, minHeight: height)
            .background(Theme.panelLight, in: RoundedRectangle(cornerRadius: 8))
        }
    }
}

/// Desktop do notebook do Diretor: pastas com os arquivos reais
/// gerados pelos agentes (documentos, relatórios, projetos e
/// imagens), para abrir, baixar/copiar para o PC e excluir.
struct DirectorDesktopView: View {
    @ObservedObject var store: OfficeStore
    var onClose: () -> Void
    @State private var openFolder: String?
    /// Padrão do sistema: pastas de agentes são subpastas de
    /// "agentes"; a raiz do notebook fica limpa.
    @State private var inAgentsFolder = false
    @State private var inProjectsFolder = false
    private func isAgentFolder(_ name: String) -> Bool {
        name.contains(" · ") && !name.hasSuffix("· Comum")
    }
    /// Nome exibido do agente: sem "Sem projeto ·", só o agente.
    private func agentDisplayName(_ folder: String) -> String {
        folder.components(separatedBy: " · ").last ?? folder
    }
    private func projectDisplayName(_ folder: String) -> String {
        folder.components(separatedBy: " · ").first ?? folder
    }
    /// Agrupamento só na exibição; nenhum arquivo real é movido.
    private var groupedAgentFolders: [(name: String, files: [DirectorFile])] {
        var by: [String: [DirectorFile]] = [:]
        for f in store.directorFolders where isAgentFolder(f.name) {
            by[agentDisplayName(f.name), default: []].append(contentsOf: f.files)
        }
        return by.map { (name: $0.key, files: $0.value.sorted { $0.modifiedAt > $1.modifiedAt }) }
            .sorted { $0.name < $1.name }
    }
    private var groupedProjectFolders: [(name: String, files: [DirectorFile])] {
        var by: [String: [DirectorFile]] = [:]
        for f in store.directorFolders {
            if f.name.contains(" · ") {
                let proj = projectDisplayName(f.name)
                if proj != "Sem projeto" { by[proj, default: []].append(contentsOf: f.files) }
            } else {
                by[f.name, default: []].append(contentsOf: f.files)
            }
        }
        return by.map { (name: $0.key, files: $0.value.sorted { $0.modifiedAt > $1.modifiedAt }) }
            .sorted { $0.name < $1.name }
    }
    private func groupedFiles(_ key: String) -> [DirectorFile] {
        if key.hasPrefix("agentes/") {
            return groupedAgentFolders.first { $0.name == String(key.dropFirst(8)) }?.files ?? []
        }
        if key.hasPrefix("projetos/") {
            return groupedProjectFolders.first { $0.name == String(key.dropFirst(9)) }?.files ?? []
        }
        return store.directorFolders.first { $0.name == key }?.files ?? []
    }
    private func displayFolderName(_ key: String) -> String {
        if key.hasPrefix("agentes/") { return String(key.dropFirst(8)) }
        if key.hasPrefix("projetos/") { return String(key.dropFirst(9)) }
        return key
    }
    @State private var selectedFile: DirectorFile?
    @State private var confirmDelete: DirectorFile?
    @State private var notice = ""

    /// Quantos itens a tela atual mostra, para a barra de caminho.
    private var visibleItemCount: Int {
        if selectedFile != nil { return 1 }
        if let openFolder {
            return groupedFiles(openFolder).count
        }
        return store.directorFolders.reduce(0) { $0 + $1.files.count }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Barra de título da janela, como um sistema operacional.
            HStack(spacing: 10) {
                if selectedFile != nil {
                    Button {
                        selectedFile = nil
                    } label: { Label("Voltar", systemImage: "chevron.left") }
                        .buttonStyle(ChromeButton())
                } else if openFolder != nil {
                    Button {
                        if let openFolder, openFolder.hasPrefix("agentes/") {
                            self.openFolder = nil
                            inAgentsFolder = true
                        } else if let openFolder, openFolder.hasPrefix("projetos/") {
                            self.openFolder = nil
                            inProjectsFolder = true
                        } else {
                            openFolder = nil
                        }
                        selectedFile = nil
                    } label: { Label(openFolder?.hasPrefix("agentes/") == true
                                      ? "agentes"
                                      : openFolder?.hasPrefix("projetos/") == true
                                      ? "projetos" : "Desktop",
                                      systemImage: "chevron.left") }
                        .buttonStyle(ChromeButton())
                } else if inAgentsFolder || inProjectsFolder {
                    Button { inAgentsFolder = false; inProjectsFolder = false } label: {
                        Label("Desktop", systemImage: "chevron.left")
                    }
                    .buttonStyle(ChromeButton())
                }
                Label(openFolder.map(displayFolderName)
                      ?? (inAgentsFolder ? "agentes"
                          : inProjectsFolder ? "projetos" : "Notebook do Diretor"),
                      systemImage: openFolder == nil ? "laptopcomputer" : "folder.fill")
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .lineLimit(1)
                Spacer(minLength: 8)
                if let root = store.driveRootURL {
                    Button {
                        NSWorkspace.shared.open(
                            store.driveOfficeURL(root: root))
                    } label: { Label("Drive no Finder", systemImage: "folder") }
                        .buttonStyle(ChromeButton())
                        .help("Abrir a pasta deste escritório no Drive")
                    Button {
                        chooseDriveFolder()
                    } label: { Label("Trocar pasta do Drive",
                                      systemImage: "arrow.triangle.2.circlepath") }
                        .buttonStyle(ChromeButton())
                        .help("Escolher outra pasta raiz do Drive dos agentes")
                }
                Button { onClose() } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(Theme.muted)
                    .help("Fechar o notebook do Diretor")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(Theme.panelLight)
            Rectangle().fill(Theme.line).frame(height: 1)
            // Barra de caminho: onde ele está e quantos itens vê.
            HStack(spacing: 7) {
                Image(systemName: selectedFile == nil ? "folder" : "doc")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.muted)
                Text(selectedFile?.name
                     ?? openFolder.map { "Desktop / \($0)" }
                     ?? (inAgentsFolder ? "Desktop / agentes"
                         : inProjectsFolder ? "Desktop / projetos"
                         : "Desktop · Drive de \(store.companyName)"))
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 8)
                if store.driveRootURL != nil, selectedFile == nil {
                    Text("\(visibleItemCount) arquivo(s)")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.muted)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .help(store.driveRootURL == nil
                  ? "O Drive dos agentes ainda não tem pasta. Escolha onde tudo que os agentes produzirem e baixarem será salvo, organizado por escritório, projeto e agente."
                  : "Drive de \(store.companyName): tudo que os agentes produzem e baixam, organizado por projeto e agente. Arquivos antigos de Documentos, Imagens, Área de Trabalho e Downloads continuam aparecendo aqui.")
            Rectangle().fill(Theme.line).frame(height: 1)
            if !notice.isEmpty {
                Text(notice).font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.top, 8)
            }
            Group {
                if let selectedFile {
                    fileDetail(selectedFile)
                } else if let openFolder {
                    folderGrid(openFolder)
                } else {
                    folderList
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity,
                   alignment: .topLeading)
            .padding(12)
            .clipped()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.panel)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16)
            .stroke(Theme.gold.opacity(0.35), lineWidth: 1))
        .shadow(color: .black.opacity(0.45), radius: 24, y: 8)
        .foregroundStyle(Theme.text)
        .confirmationDialog("Excluir este arquivo?",
                            isPresented: Binding(
                                get: { confirmDelete != nil },
                                set: { if !$0 { confirmDelete = nil } }),
                            titleVisibility: .visible) {
            if let file = confirmDelete {
                Button("Excluir \(file.name)", role: .destructive) {
                    store.deleteDirectorFile(file)
                    if selectedFile?.id == file.id { selectedFile = nil }
                    confirmDelete = nil
                    notice = "Arquivo movido para a Lixeira."
                }
            }
            Button("Cancelar", role: .cancel) { confirmDelete = nil }
        } message: {
            Text("O arquivo vai para a Lixeira do Mac.")
        }
    }

    private func chooseDriveFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Usar esta pasta"
        panel.message = "Pasta raiz do Drive dos agentes"
        if panel.runModal() == .OK, let url = panel.url {
            store.setDriveRoot(url)
            notice = "Drive dos agentes em \(url.path)"
        }
    }

    @ViewBuilder
    private var folderList: some View {
        if store.driveRootURL == nil {
            VStack(alignment: .leading, spacing: 12) {
                Image(systemName: "externaldrive.fill.badge.plus")
                    .font(.system(size: 44)).foregroundStyle(Theme.gold)
                Text("Defina a pasta do Drive dos agentes")
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                Text("É lá que imagens, documentos e downloads dos agentes serão salvos, em Escritórios/\(store.companyName)/Projetos/<projeto>/Agentes/<agente>.")
                    .font(.system(size: 12)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                Button { chooseDriveFolder() } label: {
                    Label("Adicionar pasta", systemImage: "folder.badge.plus")
                }
                .buttonStyle(ChromeButton(primary: true))
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.panelLight,
                        in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14)
                .stroke(Theme.gold.opacity(0.45), lineWidth: 1))
            Spacer()
        } else if store.directorFolders.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Nenhum arquivo ainda.")
                    .font(.system(size: 14, weight: .semibold))
                Text("Quando um agente salvar um documento, gerar uma imagem ou entregar um relatório/projeto, o arquivo aparece aqui, na pasta dele.")
                    .font(.system(size: 12)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
        } else {
            ThinScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    let recent = store.directorFolders
                        .flatMap(\.files)
                        .sorted { $0.modifiedAt > $1.modifiedAt }
                        .prefix(8)
                    if !recent.isEmpty {
                        Text("RECENTES")
                            .font(.system(size: 10, weight: .bold,
                                          design: .monospaced))
                            .foregroundStyle(Theme.muted)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 118),
                                                     spacing: 10)],
                                  alignment: .leading, spacing: 10) {
                            ForEach(Array(recent)) { file in
                                Button { selectedFile = file } label: {
                                    VStack(alignment: .leading, spacing: 6) {
                                        fileThumbnail(file, height: 54)
                                        Text(file.name)
                                            .font(.system(size: 11,
                                                          weight: .medium))
                                            .lineLimit(2)
                                        Text(displayFolderName(isAgentFolder(file.folder) ? "agentes/" + agentDisplayName(file.folder) : file.folder))
                                            .font(.system(size: 10))
                                            .foregroundStyle(Theme.accent)
                                            .lineLimit(1)
                                    }
                                    .frame(maxWidth: .infinity,
                                           alignment: .leading)
                                    .padding(8)
                                    .background(Theme.panelLight,
                                                in: RoundedRectangle(
                                                    cornerRadius: 12))
                                }
                                .buttonStyle(.plain)
                                .help(file.name)
                            }
                        }
                        Text("PASTAS")
                            .font(.system(size: 10, weight: .bold,
                                          design: .monospaced))
                            .foregroundStyle(Theme.muted)
                    }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 118), spacing: 10)],
                          alignment: .leading, spacing: 10) {
                    if inAgentsFolder {
                        ForEach(groupedAgentFolders, id: \.name) { folder in
                            folderCard(name: folder.name, count: folder.files.count) {
                                openFolder = "agentes/\(folder.name)"
                            }
                        }
                    } else if inProjectsFolder {
                        ForEach(groupedProjectFolders, id: \.name) { folder in
                            folderCard(name: folder.name, count: folder.files.count) {
                                openFolder = "projetos/\(folder.name)"
                            }
                        }
                    } else {
                        // Raiz do sistema: só "agentes" e "projetos".
                        folderCard(name: "agentes",
                                   count: groupedAgentFolders.reduce(0) { $0 + $1.files.count }) {
                            inAgentsFolder = true
                        }
                        folderCard(name: "projetos",
                                   count: groupedProjectFolders.reduce(0) { $0 + $1.files.count }) {
                            inProjectsFolder = true
                        }
                    }
                }
                }
            }
        }
    }

    private func folderCard(name: String, count: Int,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: "folder.fill")
                    .font(.system(size: 52))
                    .foregroundStyle(Color(hex: 0xE8C15A))
                Text(name)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(2).multilineTextAlignment(.center)
                Text("\(count) arquivo(s)")
                    .font(.system(size: 11)).foregroundStyle(Theme.muted)
            }
            .frame(maxWidth: .infinity)
            .padding(14)
            .background(Theme.panelLight,
                        in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func folderGrid(_ folder: String) -> some View {
        let files = groupedFiles(folder)
        if files.isEmpty {
            Text("Pasta vazia.").font(.system(size: 12)).foregroundStyle(Theme.muted)
            Spacer()
        } else {
            ThinScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 118), spacing: 10)],
                          alignment: .leading, spacing: 10) {
                    ForEach(files) { file in
                        Button { selectedFile = file } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                fileThumbnail(file, height: 72)
                                Text(file.name)
                                    .font(.system(size: 11, weight: .medium))
                                    .lineLimit(2)
                                Text(file.modifiedAt.formatted(
                                    date: .abbreviated, time: .shortened))
                                    .font(.system(size: 10)).foregroundStyle(Theme.muted)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(8)
                            .background(Theme.panelLight,
                                        in: RoundedRectangle(cornerRadius: 12))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func fileDetail(_ file: DirectorFile) -> some View {
        HStack(alignment: .top, spacing: 12) {
            filePreview(file)
                .frame(maxWidth: .infinity, maxHeight: .infinity,
                       alignment: .top)
                .clipped()
            ThinScrollView {
            VStack(alignment: .leading, spacing: 9) {
                authorCard(file)
                VStack(alignment: .leading, spacing: 3) {
                    Text(file.name)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                    Text("\(file.modifiedAt.formatted(date: .abbreviated, time: .shortened)) · \(ByteCountFormatter.string(fromByteCount: file.sizeBytes, countStyle: .file))")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.muted)
                        .lineLimit(1)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("CAMINHO")
                        .font(.system(size: 9, weight: .bold,
                                      design: .monospaced))
                        .foregroundStyle(Theme.muted)
                    Text(file.url.path)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(Theme.muted)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                        .help(file.url.path)
                }
                VStack(alignment: .leading, spacing: 6) {
                    Button {
                        NSWorkspace.shared.open(file.url)
                    } label: { Label("Abrir", systemImage: "arrow.up.forward.app") }
                        .buttonStyle(ChromeButton(primary: true, compact: true))
                    Button {
                        saveAs(file)
                    } label: { Label("Salvar como…", systemImage: "arrow.down.doc") }
                        .buttonStyle(ChromeButton(compact: true))
                    Button {
                        if let path = store.copyDirectorFile(file, toDownloads: false) {
                            notice = "Cópia salva na Área de Trabalho: \(path)"
                        } else {
                            notice = "Não consegui copiar para a Área de Trabalho."
                        }
                    } label: { Label("Copiar p/ Área de Trabalho", systemImage: "desktopcomputer") }
                        .buttonStyle(ChromeButton(compact: true))
                    Button {
                        if let path = store.copyDirectorFile(file, toDownloads: true) {
                            notice = "Cópia salva em Downloads: \(path)"
                        } else {
                            notice = "Não consegui copiar para Downloads."
                        }
                    } label: { Label("Copiar p/ Downloads", systemImage: "arrow.down.circle") }
                        .buttonStyle(ChromeButton(compact: true))
                    HStack(spacing: 6) {
                        Button {
                            NSWorkspace.shared.activateFileViewerSelecting([file.url])
                        } label: { Label("Mostrar no Finder", systemImage: "folder") }
                            .buttonStyle(ChromeButton(compact: true))
                        Button { confirmDelete = file } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(ChromeButton())
                        .help("Excluir arquivo")
                    }
                }
            }
            .frame(width: 248, alignment: .leading)
            .padding(.bottom, 4)
            }
            .frame(width: 260)
            .frame(maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity,
               alignment: .topLeading)
    }

    /// Quem gerou o arquivo: bonequinho e nome do agente na cor
    /// dele, com o projeto embaixo. Sem agente identificável
    /// (arquivo antigo fora do Drive), o cartão não aparece.
    @ViewBuilder
    private func authorCard(_ file: DirectorFile) -> some View {
        let author = fileAuthor(file)
        if !author.name.isEmpty {
            let color = author.agent.map {
                Color(hex: $0.identityColor.hex)
            } ?? Theme.gold
            HStack(spacing: 9) {
                AgentAvatar(appearance: author.agent?.appearance ?? 0,
                            identityColor: author.agent?.identityColor.hex)
                    .scaleEffect(0.82)
                    .frame(width: 30, height: 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text("GERADO POR")
                        .font(.system(size: 9, weight: .bold,
                                      design: .monospaced))
                        .foregroundStyle(Theme.muted)
                    Text(author.name)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(color)
                        .lineLimit(1)
                    if !author.project.isEmpty {
                        Text(author.project)
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.muted)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(color.opacity(0.13),
                        in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10)
                .stroke(color.opacity(0.35), lineWidth: 1))
        }
    }

    private func fileAuthor(_ file: DirectorFile)
        -> (name: String, project: String, agent: Agent?) {
        var name = ""
        var project = ""
        let parts = file.url.pathComponents
        if let index = parts.firstIndex(of: "Agentes"),
           index + 1 < parts.count {
            name = parts[index + 1]
            if index >= 2, parts[index - 2] == "Projetos" {
                project = parts[index - 1]
            }
        } else {
            let folderParts = file.folder
                .components(separatedBy: " · ")
            if folderParts.count >= 2 {
                project = folderParts.dropLast()
                    .joined(separator: " · ")
                name = folderParts.last ?? ""
            }
        }
        let agent = store.actors.first {
            $0.agent.name == name
        }?.agent
        return (name, project, agent)
    }

    private func saveAs(_ file: DirectorFile) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = file.name
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let destination = panel.url {
            do {
                if FileManager.default.fileExists(atPath: destination.path) {
                    try FileManager.default.removeItem(at: destination)
                }
                try FileManager.default.copyItem(at: file.url, to: destination)
                store.registerDirectorFile(destination.path)
                notice = "Arquivo baixado para \(destination.path)"
            } catch {
                notice = "Não consegui salvar: \(error.localizedDescription)"
            }
        }
    }

    private func detailRow(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label.uppercased())
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundStyle(Theme.muted)
            Text(value).font(.system(size: 12, weight: .medium))
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
    }

    @ViewBuilder
    private func fileThumbnail(_ file: DirectorFile, height: CGFloat) -> some View {
        if file.isImage, let nsImage = NSImage(contentsOf: file.url) {
            Image(nsImage: nsImage)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: .infinity)
                .frame(height: height)
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: 8))
        } else {
            VStack(spacing: 6) {
                Image(systemName: fileIcon(file)).font(.system(size: 28))
                Text(file.url.pathExtension.uppercased())
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
            }
            .foregroundStyle(Theme.muted)
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 8))
        }
    }

    @ViewBuilder
    private func filePreview(_ file: DirectorFile) -> some View {
        if ["wav", "mp3", "m4a", "aac", "ogg", "aiff", "flac", "caf"].contains(
            file.url.pathExtension.lowercased()) {
            DirectorAudioPreview(url: file.url)
                .id(file.url)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .frame(minHeight: 220)
        } else if ["mp4", "mov", "m4v", "webm"].contains(
            file.url.pathExtension.lowercased()) {
            DirectorVideoPreview(url: file.url)
                .id(file.url)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .frame(minHeight: 320)
                .clipShape(RoundedRectangle(cornerRadius: 10))
        } else if file.isImage, let nsImage = NSImage(contentsOf: file.url) {
            Image(nsImage: nsImage)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 10))
        } else if ["txt", "md", "csv", "json"].contains(
                    file.url.pathExtension.lowercased()),
                  let text = try? String(contentsOf: file.url, encoding: .utf8) {
            ThinScrollView {
                Text(String(text.prefix(20000)))
                    .font(.system(size: 12))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(10)
            .background(Theme.panelLight, in: RoundedRectangle(cornerRadius: 10))
        } else {
            fileThumbnail(file, height: 300)
        }
    }

    private func fileIcon(_ file: DirectorFile) -> String {
        switch file.url.pathExtension.lowercased() {
        case "pdf": return "doc.richtext.fill"
        case "txt", "md": return "doc.text.fill"
        case "png", "jpg", "jpeg", "webp", "gif": return "photo.fill"
        case "zip": return "archivebox.fill"
        case "mp4", "mov", "m4v", "webm": return "film.fill"
        case "mp3", "wav", "m4a", "aac", "ogg", "aiff", "flac": return "waveform"
        default: return "doc.fill"
        }
    }
}


/// Prévia de vídeo do notebook do Diretor.
///
/// O player NÃO usa o `VideoPlayer` do SwiftUI: dentro da sheet do
/// Diretor, que redesenha junto com o relógio do escritório várias
/// vezes por segundo, o `VideoPlayer` recriava/atualizava a view do
/// AVKit a cada redesenho e derrubava o app ao abrir um vídeo
/// (crash de 29/12 e de novo em 30/12, com MP4 H.264 comum).
/// Aqui o `AVPlayerView` é criado uma única vez em `makeNSView`,
/// fora do caminho de redesenho, e só troca se o player mudar.
/// Antes de tocar, o arquivo é validado (existe, não está vazio,
/// é reproduzível e tem trilha de vídeo): formato ou arquivo que
/// o app não toca declara o problema e oferece o player padrão
/// do Mac, sem fechar o OfficeAgents.
/// Player de áudio do notebook do Diretor: WAV, MP3, M4A, AAC,
/// OGG e demais formatos que o Mac toca. Play/pause, progresso
/// arrastável e tempo atual/total; formato que não toca declara
/// e oferece o player padrão como reserva.
struct DirectorAudioPreview: View {
    let url: URL
    @State private var player: AVAudioPlayer?
    @State private var playing = false
    @State private var current: Double = 0
    @State private var failed = false
    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "waveform").font(.system(size: 44))
                .foregroundStyle(Theme.muted)
            Text(url.lastPathComponent).font(.system(size: 13, weight: .semibold))
                .lineLimit(2).multilineTextAlignment(.center)
            if failed {
                Text("Este formato (\(url.pathExtension.uppercased())) não tocou dentro do app.")
                    .font(.system(size: 12)).foregroundStyle(Theme.muted)
                Button("Abrir no player padrão") { NSWorkspace.shared.open(url) }
                    .buttonStyle(ChromeButton(primary: true))
            } else if let player {
                HStack(spacing: 12) {
                    Button {
                        if playing { player.pause() } else { player.play() }
                        playing.toggle()
                    } label: {
                        Image(systemName: playing ? "pause.circle.fill" : "play.circle.fill")
                            .font(.system(size: 40))
                    }.buttonStyle(.plain)
                    Text(timeText(current)).font(.system(size: 12, design: .monospaced))
                    Slider(value: Binding(get: { current }, set: {
                        current = $0; player.currentTime = $0
                    }), in: 0...max(player.duration, 0.1))
                    Text(timeText(player.duration)).font(.system(size: 12, design: .monospaced))
                }.padding(.horizontal, 24)
            } else { ProgressView() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 10))
        .task(id: url) {
            do { player = try AVAudioPlayer(contentsOf: url); player?.prepareToPlay() }
            catch { failed = true }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 250_000_000)
                if let player, playing {
                    current = player.currentTime
                    if !player.isPlaying { playing = false; current = 0 }
                }
            }
        }
        .onDisappear { player?.stop() }
    }
    private func timeText(_ s: Double) -> String {
        String(format: "%d:%02d", Int(s) / 60, Int(s) % 60)
    }
}

struct DirectorVideoPreview: View {
    let url: URL
    @State private var player: AVPlayer?
    @State private var loadFailed = false

    private var isPlayable: Bool {
        ["mp4", "mov", "m4v"].contains(url.pathExtension.lowercased())
    }

    var body: some View {
        Group {
            if !isPlayable {
                fallbackView(
                    "Este formato (\(url.pathExtension.uppercased())) não toca dentro do app.")
            } else if loadFailed {
                fallbackView(
                    "Não consegui tocar este vídeo dentro do app. Ele pode estar incompleto ou num formato que o app não lê.")
            } else if let player {
                StableVideoPlayerView(player: player)
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Theme.panel)
            }
        }
        .task(id: url) {
            await preparePlayer()
        }
        .onDisappear {
            player?.pause()
        }
    }

    private func fallbackView(_ message: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "film.fill").font(.system(size: 40))
            Text(message)
                .font(.system(size: 12))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)
            Button("Abrir no player padrão") {
                NSWorkspace.shared.open(url)
            }
            .buttonStyle(ChromeButton(primary: true))
        }
        .foregroundStyle(Theme.muted)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.panel)
    }

    /// Valida o arquivo antes de criar o player. Qualquer falha
    /// vira estado declarado (`loadFailed`), nunca crash.
    private func preparePlayer() async {
        guard isPlayable, player == nil else { return }
        let values = try? url.resourceValues(
            forKeys: [.fileSizeKey, .isRegularFileKey])
        guard values?.isRegularFile == true,
              (values?.fileSize ?? 0) > 0 else {
            loadFailed = true
            return
        }
        let asset = AVURLAsset(url: url)
        do {
            let playable = try await asset.load(.isPlayable)
            let videoTracks = try await asset.loadTracks(
                withMediaType: .video)
            guard !Task.isCancelled else { return }
            guard playable, !videoTracks.isEmpty else {
                loadFailed = true
                return
            }
            player = AVPlayer(playerItem: AVPlayerItem(asset: asset))
        } catch {
            if !Task.isCancelled {
                loadFailed = true
            }
        }
    }
}

/// `AVPlayerView` estável: criado uma vez, fora do redesenho do
/// SwiftUI. `updateNSView` não faz nada enquanto o player for o
/// mesmo, e ao sair da tela pausa e solta o player.
private struct StableVideoPlayerView: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .inline
        view.videoGravity = .resizeAspect
        view.player = player
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        if view.player !== player {
            view.player = player
        }
    }

    static func dismantleNSView(_ view: AVPlayerView,
                                coordinator: ()) {
        view.player?.pause()
        view.player = nil
    }
}

/// Pontinhos pulsantes nas cores dos agentes que estão usando o
/// navegador agora (background inclusive). Para quando ninguém usa.
struct BrowsingDots: View {
    let agents: [Agent]
    @State private var pulsing = false
    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(agents.prefix(4).enumerated()), id: \.element.id) { index, agent in
                Circle()
                    .fill(Color(hex: agent.identityColor.hex))
                    .frame(width: 5, height: 5)
                    .scaleEffect(pulsing ? 1.4 : 0.75)
                    .opacity(pulsing ? 1 : 0.55)
                    .animation(.easeInOut(duration: 0.55)
                        .repeatForever(autoreverses: true)
                        .delay(Double(index) * 0.14), value: pulsing)
            }
        }
        .onAppear { pulsing = true }
    }
}

/// Navegador interno: abas identificadas pelo agente acima da aba,
/// várias abas por agente ao mesmo tempo, sessões separadas.
struct BrowserPanelView: View {
    @ObservedObject var store: OfficeStore
    let onClose: () -> Void
    @State private var address = ""
    @State private var grantTabID: UUID?

    private var selectedTab: BrowserTab? {
        store.browserTabs.first { $0.id == store.selectedBrowserTabID }
            ?? store.browserTabs.last
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Label("Navegador", systemImage: "globe")
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                Spacer()
                Button {
                    let tab = store.openBrowserTab(agent: nil)
                    address = tab.urlString
                } label: { Label("Nova aba", systemImage: "plus") }
                Button("Fechar") { onClose() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(14)
            if store.browserTabs.isEmpty {
                VStack(spacing: 10) {
                    Text("Nenhuma aba aberta.")
                        .foregroundStyle(Theme.muted)
                    Text("Agentes com \"Pode usar o navegador\" ligado abrem abas próprias aqui, várias ao mesmo tempo, com o nome deles acima da aba.")
                        .font(.system(size: 12)).foregroundStyle(Theme.muted)
                        .multilineTextAlignment(.center).frame(maxWidth: 460)
                    Button("Abrir minha aba") {
                        _ = store.openBrowserTab(agent: nil)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(store.browserTabs) { tab in
                            VStack(alignment: .leading, spacing: 1) {
                                HStack(spacing: 4) {
                                    if let tabAgent = store.actors.first(where: { $0.id == tab.agentID })?.agent {
                                        Circle().fill(Color(hex: tabAgent.identityColor.hex))
                                            .frame(width: 9, height: 9)
                                    }
                                    Text(tab.ownerDisplayName)
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundStyle(store.actors.first(where: { $0.id == tab.agentID })
                                            .map { Color(hex: $0.agent.identityColor.hex) } ?? Theme.text)
                                    ForEach(store.activeBrowserAgents(for: tab.id), id: \.id) { usingAgent in
                                        HStack(spacing: 3) {
                                            BrowsingDots(agents: [usingAgent])
                                            Text(usingAgent.name)
                                                .font(.system(size: 11, weight: .bold))
                                                .foregroundStyle(Color(hex: usingAgent.identityColor.hex))
                                        }
                                        .padding(.horizontal, 5).padding(.vertical, 1)
                                        .background(Color(hex: usingAgent.identityColor.hex).opacity(0.22),
                                                    in: Capsule())
                                    }
                                    Button {
                                        grantTabID = tab.id
                                    } label: {
                                        Image(systemName: (tab.grants ?? []).isEmpty
                                              ? "lock.fill" : "lock.open.fill")
                                            .font(.system(size: 9))
                                            .foregroundStyle(Theme.muted)
                                    }
                                    .buttonStyle(.plain)
                                    .fastTooltip("Quem pode usar esta aba")
                                    Spacer()
                                    Button {
                                        store.closeBrowserTab(tab.id)
                                    } label: {
                                        Image(systemName: "xmark")
                                            .font(.system(size: 9, weight: .bold))
                                    }
                                    .buttonStyle(.plain)
                                    .help("Fechar aba de \(tab.ownerDisplayName)")
                                }
                                Text(tab.title.isEmpty ? tab.urlString : tab.title)
                                    .font(.system(size: 10)).foregroundStyle(Theme.muted)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .frame(width: 190, alignment: .leading)
                            .background {
                                RoundedRectangle(cornerRadius: 8)
                                    .fill(selectedTab?.id == tab.id ? Theme.panelLight : Theme.panel)
                                if let tabAgent = store.actors.first(where: { $0.id == tab.agentID })?.agent {
                                    RoundedRectangle(cornerRadius: 8)
                                        .fill(Color(hex: tabAgent.identityColor.hex)
                                            .opacity(selectedTab?.id == tab.id ? 0.28 : 0.15))
                                }
                            }
                            .overlay(RoundedRectangle(cornerRadius: 8)
                                .stroke(store.actors.first(where: { $0.id == tab.agentID })
                                            .map { Color(hex: $0.agent.identityColor.hex)
                                                .opacity(selectedTab?.id == tab.id ? 0.95 : 0.55) }
                                        ?? (selectedTab?.id == tab.id ? Color.accentColor : Theme.line),
                                        lineWidth: selectedTab?.id == tab.id ? 2 : 1.5))
                            .onTapGesture {
                                store.selectedBrowserTabID = tab.id
                                address = tab.urlString
                            }
                            .contextMenu {
                                Button("Quem pode usar esta aba…") {
                                    grantTabID = tab.id
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 12)
                }
                if let tab = selectedTab {
                    HStack(spacing: 8) {
                        Button {
                            store.browserWebView(for: tab).goBack()
                        } label: { Image(systemName: "chevron.left") }
                        Button {
                            store.browserWebView(for: tab).goForward()
                        } label: { Image(systemName: "chevron.right") }
                        Button {
                            store.browserWebView(for: tab).reload()
                        } label: { Image(systemName: "arrow.clockwise") }
                        TextField("Endereço", text: $address)
                            .textFieldStyle(AppTextFieldStyle())
                            .onSubmit { store.navigateBrowserTab(tab.id, urlString: address) }
                        Button("Ir") { store.navigateBrowserTab(tab.id, urlString: address) }
                        Divider().frame(height: 18)
                        Button {
                            store.setBrowserZoom(store.browserZoom - 0.1)
                        } label: { Image(systemName: "minus.magnifyingglass") }
                        .help("Diminuir zoom do navegador")
                        Button {
                            store.setBrowserZoom(1)
                        } label: {
                            Text("\(Int((store.browserZoom * 100).rounded()))%")
                                .font(.system(size: 12, weight: .semibold))
                                .frame(width: 44)
                        }
                        .help("Voltar o zoom a 100%")
                        Button {
                            store.setBrowserZoom(store.browserZoom + 0.1)
                        } label: { Image(systemName: "plus.magnifyingglass") }
                        .help("Aumentar zoom do navegador")
                    }
                    .padding(10)
                    // Todas as abas vivas na hierarquia, mesmo fora do
                    // topo: aba em segundo plano não pausa nem congela
                    // (10 agentes ao mesmo tempo, cada um nas suas).
                    ZStack {
                        ForEach(store.browserTabs) { eachTab in
                            BrowserWebView(store: store, tab: eachTab)
                                .opacity(eachTab.id == tab.id ? 1 : 0)
                                .allowsHitTesting(eachTab.id == tab.id)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .frame(width: 980, height: 680)
        .background(Theme.panel)
        .onAppear { address = selectedTab?.urlString ?? "" }
        .onChange(of: store.selectedBrowserTabID) { _, _ in
            address = selectedTab?.urlString ?? ""
        }
        .sheet(isPresented: Binding(
            get: { grantTabID != nil },
            set: { if !$0 { grantTabID = nil } })) {
            if let tabID = grantTabID,
               let tab = store.browserTabs.first(where: { $0.id == tabID }) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Quem pode usar esta aba")
                                .font(.system(size: 16, weight: .bold, design: .rounded))
                            Text(tab.title.isEmpty ? tab.urlString : tab.title)
                                .font(.system(size: 11)).foregroundStyle(Theme.muted)
                                .lineLimit(1)
                        }
                        Spacer()
                        Button("Fechar") { grantTabID = nil }
                            .keyboardShortcut(.cancelAction)
                    }
                    if store.actors.isEmpty {
                        Text("Nenhum agente cadastrado.")
                            .foregroundStyle(Theme.muted)
                    } else {
                        ThinScrollView {
                            VStack(spacing: 8) {
                                ForEach(store.actors) { actor in
                                    HStack(spacing: 10) {
                                        Circle()
                                            .fill(Color(hex: actor.agent.identityColor.hex))
                                            .frame(width: 10, height: 10)
                                        Text(actor.agent.name)
                                            .font(.system(size: 13, weight: .semibold))
                                            .frame(width: 110, alignment: .leading)
                                        Picker("", selection: Binding(
                                            get: {
                                                switch tab.access(for: actor.id) {
                                                case .read: return "read"
                                                case .action: return "action"
                                                default: return "none"
                                                }
                                            },
                                            set: { value in
                                                store.setBrowserTabGrant(
                                                    tabID: tab.id,
                                                    agentID: actor.id,
                                                    access: value == "read" ? .read
                                                        : value == "action" ? .action : nil)
                                            })) {
                                            Text("Sem acesso").tag("none")
                                            Text("Só leitura").tag("read")
                                            Text("Leitura e ação").tag("action")
                                        }
                                        .pickerStyle(.segmented)
                                        .labelsHidden()
                                    }
                                    .padding(.horizontal, 10).padding(.vertical, 7)
                                    .background(Theme.panelLight,
                                                in: RoundedRectangle(cornerRadius: 8))
                                }
                            }
                        }
                    }
                    Text("Sem acesso: o agente nem vê a aba. Só leitura: vê a página, sem clicar nem preencher. Leitura e ação: pode navegar, clicar e preencher (senha nunca).")
                        .font(.system(size: 11)).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(18)
                .frame(width: 560)
                .frame(maxHeight: 560)
                .background(Theme.panel)
            }
        }
    }
}

struct BrowserWebView: NSViewRepresentable {
    @ObservedObject var store: OfficeStore
    let tab: BrowserTab

    func makeCoordinator() -> Coordinator { Coordinator(store: store, tabID: tab.id) }

    func makeNSView(context: Context) -> WKWebView {
        // navigationDelegate é do store: downloads caem no Drive.
        store.browserWebView(for: tab)
    }

    func updateNSView(_ webView: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate {
        let store: OfficeStore
        let tabID: UUID
        init(store: OfficeStore, tabID: UUID) {
            self.store = store
            self.tabID = tabID
        }
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            Task { @MainActor in store.refreshBrowserTab(tabID) }
        }
    }
}

/// Primeira vez do Drive dos agentes: escolher a pasta raiz onde
/// tudo que os agentes produzirem e baixarem será salvo.
struct DriveSetupView: View {
    @ObservedObject var store: OfficeStore

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: "externaldrive.fill")
                    .font(.system(size: 34)).foregroundStyle(Theme.gold)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Drive dos agentes")
                        .font(.system(size: 20, weight: .bold,
                                      design: .rounded))
                    Text("Onde o escritório guarda o que produz")
                        .font(.system(size: 12)).foregroundStyle(Theme.muted)
                }
                Spacer()
            }
            if !store.driveSetupReason.isEmpty {
                Text(store.driveSetupReason)
                    .font(.system(size: 13))
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 8) {
                Label("Escritórios/\(store.companyName)/Projetos/<projeto>/Agentes/<agente>",
                      systemImage: "folder.fill")
                Label("Imagens, documentos e downloads do navegador caem lá, sem sobrescrever",
                      systemImage: "arrow.down.doc.fill")
                Label("Você vê tudo organizado no notebook do Diretor",
                      systemImage: "laptopcomputer")
            }
            .font(.system(size: 12)).foregroundStyle(Theme.muted)
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.panelLight,
                        in: RoundedRectangle(cornerRadius: 12))
            HStack(spacing: 10) {
                Button { store.cancelDriveSetup() } label: {
                    Text("Agora não")
                }
                .buttonStyle(ChromeButton())
                Spacer()
                Button { choose() } label: {
                    Label("Adicionar pasta", systemImage: "folder.badge.plus")
                }
                .buttonStyle(ChromeButton(primary: true))
            }
        }
        .padding(24)
        .frame(width: 520)
        .background(Theme.panel)
        .foregroundStyle(Theme.text)
        .overlay(RoundedRectangle(cornerRadius: 0)
            .stroke(Theme.gold.opacity(0.35), lineWidth: 1))
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Usar esta pasta"
        panel.message = "Pasta raiz do Drive dos agentes"
        if panel.runModal() == .OK, let url = panel.url {
            store.setDriveRoot(url)
        }
    }
}

/// Tela Modelos: biblioteca de modelos reais (foco nos gratuitos
/// que funcionam de verdade) para criar agente num clique ou
/// adicionar a um agente existente, com Pegar chave e o campo de
/// colar a chave no cofre ali mesmo, sem senha.
struct ModelLibraryView: View {
    @ObservedObject var store: OfficeStore
    var onClose: () -> Void
    @State private var search = ""
    @State private var filter = "Todos"
    @State private var expandedID: String?
    @State private var agentName = ""
    @State private var keyDraft = ""
    @State private var accountDraft = ""
    @State private var targetAgentID: UUID?
    @State private var notice = ""
    /// Conferência do catálogo real: true = no catálogo,
    /// false = fora dele, ausente = não conferido (sem chave).
    /// A lista conferida fica GUARDADA entre aberturas: a tela
    /// abre direto nela, sem mostrar a lista antiga e trocar na
    /// frente do usuário. A atualização roda em segundo plano e,
    /// se mudar algo, a lista nova substitui a guardada.
    @State private var availability: [String: Bool]
    /// true só na primeiríssima abertura, sem lista guardada:
    /// aí mostra "conferindo" em vez da lista sem conferência.
    @State private var checkingCatalog: Bool
    @State private var refreshingCatalog = false
    @State private var checkedAt: Date?
    @State private var testResults: [String: String] = [:]
    @State private var testingID: String?
    /// Modelos instalados no Ollama deste Mac. Também guardados:
    /// reabrir mostra a última lista lida da máquina enquanto a
    /// leitura nova roda em segundo plano.
    @State private var localModels: [CatalogModel]
    @State private var localStatus: String
    @State private var loadingLocalModels: Bool
    /// Favoritos do usuário, guardados pelos IDs dos modelos e
    /// lembrados entre aberturas do app.
    @AppStorage("favoriteCatalogModels") private var favoriteIDsRaw = ""

    private static let availabilityCacheKey = "modelCatalogAvailabilityCache"
    private static let checkedAtCacheKey = "modelCatalogCheckedAt"
    private static let localModelsCacheKey = "modelLocalModelsCache"
    private static let localStatusCacheKey = "modelLocalStatusCache"

    init(store: OfficeStore, onClose: @escaping () -> Void) {
        _store = ObservedObject(wrappedValue: store)
        self.onClose = onClose
        let checked = UserDefaults.standard.double(forKey: Self.checkedAtCacheKey)
        let localIDs = Self.cachedLocalModelIDs()
        let cachedStatus = UserDefaults.standard.string(forKey: Self.localStatusCacheKey) ?? ""
        _availability = State(initialValue: Self.cachedAvailability())
        _checkedAt = State(initialValue: checked > 0 ? Date(timeIntervalSince1970: checked) : nil)
        _checkingCatalog = State(initialValue: checked <= 0)
        _localModels = State(initialValue: localIDs.map(Self.localCatalogModel))
        _localStatus = State(initialValue: cachedStatus.isEmpty
            ? "Procurando modelos instalados no Ollama deste Mac…"
            : cachedStatus)
        _loadingLocalModels = State(initialValue: cachedStatus.isEmpty)
    }

    /// Lista conferida guardada, só com modelos que ainda estão
    /// na biblioteca (ou locais): modelo que saiu da biblioteca
    /// não volta pela porta do cache.
    private static func cachedAvailability() -> [String: Bool] {
        guard let data = UserDefaults.standard.data(forKey: availabilityCacheKey),
              let decoded = try? JSONDecoder().decode([String: Bool].self, from: data)
        else { return [:] }
        return pruned(decoded)
    }

    private static func pruned(_ values: [String: Bool]) -> [String: Bool] {
        let known = Set(CatalogModel.library.map(\.id))
        let ollamaPrefix = ModelProvider.ollama.rawValue + "|"
        return values.filter { known.contains($0.key) || $0.key.hasPrefix(ollamaPrefix) }
    }

    private static func cachedLocalModelIDs() -> [String] {
        guard let data = UserDefaults.standard.data(forKey: localModelsCacheKey),
              let decoded = try? JSONDecoder().decode([String].self, from: data)
        else { return [] }
        return decoded
    }

    private static func localCatalogModel(_ modelID: String) -> CatalogModel {
        let embedding = modelID.lowercased().contains("embed")
        return CatalogModel(
            name: modelID,
            provider: .ollama,
            modelID: modelID,
            kind: .text,
            isFree: true,
            isLocal: true,
            summary: embedding
                ? "Modelo de embeddings instalado neste Mac pelo Ollama, sem chave e sem custo. Pode não servir para conversa."
                : "Instalado neste Mac pelo Ollama, sem chave e sem custo.")
    }

    /// Guarda a lista conferida como a lista permanente da tela.
    private func saveCatalogCache() {
        let prunedValues = Self.pruned(availability)
        if let data = try? JSONEncoder().encode(prunedValues) {
            UserDefaults.standard.set(data, forKey: Self.availabilityCacheKey)
        }
        let now = Date()
        checkedAt = now
        UserDefaults.standard.set(now.timeIntervalSince1970, forKey: Self.checkedAtCacheKey)
    }

    private func saveLocalCache() {
        if let data = try? JSONEncoder().encode(localModels.map(\.modelID)) {
            UserDefaults.standard.set(data, forKey: Self.localModelsCacheKey)
        }
        UserDefaults.standard.set(localStatus, forKey: Self.localStatusCacheKey)
    }

    private var catalogStatusLine: String {
        var parts: [String] = []
        if refreshingCatalog {
            parts.append("Atualizando em segundo plano, sem trocar a lista na tela…")
        } else if let checkedAt {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "pt_BR")
            formatter.dateStyle = .short
            formatter.timeStyle = .short
            parts.append("Lista conferida em \(formatter.string(from: checkedAt)) e guardada — reabrir mostra esta mesma lista.")
        }
        if removedCatalogCount > 0 {
            parts.append("\(removedCatalogCount) modelo(s) fora do catálogo atual saíram da lista.")
        }
        return parts.joined(separator: " ")
    }

    private var favoriteIDs: Set<String> {
        Set(favoriteIDsRaw.split(separator: "\n").map(String.init))
    }

    private func isFavorite(_ model: CatalogModel) -> Bool {
        favoriteIDs.contains(model.id)
    }

    private func toggleFavorite(_ model: CatalogModel) {
        var ids = favoriteIDs
        if ids.contains(model.id) {
            ids.remove(model.id)
        } else {
            ids.insert(model.id)
        }
        favoriteIDsRaw = ids.sorted().joined(separator: "\n")
    }

    /// Biblioteca web + modelos locais instalados (os locais
    /// fixos da biblioteca não entram: só os da máquina).
    private var allModels: [CatalogModel] {
        CatalogModel.library.filter { !$0.isLocal } + localModels
    }

    /// Favoritos que não estão na biblioteca nem instalados
    /// localmente — ex.: favoritados nas configurações de um
    /// agente. Entram só no filtro Favoritos, com o nome que o
    /// modelo tem no agente quando ele ainda existe.
    private var extraFavoriteModels: [CatalogModel] {
        let known = Set(allModels.map(\.id))
        return favoriteIDs.subtracting(known).sorted().compactMap { favoriteID in
            guard let separator = favoriteID.firstIndex(of: "|") else { return nil }
            let providerRaw = String(favoriteID[..<separator])
            let modelID = String(favoriteID[favoriteID.index(after: separator)...])
            guard let provider = ModelProvider(rawValue: providerRaw),
                  !modelID.isEmpty else { return nil }
            let config = store.actors.flatMap(\.agent.models).first {
                $0.provider == provider && $0.modelID == modelID
            }
            return CatalogModel(
                name: config?.displayName ?? modelID,
                provider: provider,
                modelID: modelID,
                kind: config?.effectiveKind ?? .text,
                isFree: provider == .ollama,
                isLocal: provider == .ollama,
                summary: "Favoritado nas configurações de um agente.")
        }
    }

    private var filtered: [CatalogModel] {
        let favorites = favoriteIDs
        let base = filter == "Favoritos" ? allModels + extraFavoriteModels : allModels
        return base.filter { availability[$0.id] != false }.filter { model in
            let matchesFilter: Bool
            switch filter {
            case "Favoritos": matchesFilter = favorites.contains(model.id)
            case "Grátis": matchesFilter = model.isFree
            case "Texto": matchesFilter = model.kind == .text
            case "Imagem": matchesFilter = model.kind == .image
            case "Local": matchesFilter = model.isLocal
            default: matchesFilter = true
            }
            let query = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let matchesSearch = query.isEmpty
                || model.name.lowercased().contains(query)
                || model.modelID.lowercased().contains(query)
                || model.provider.rawValue.lowercased().contains(query)
                || model.summary.lowercased().contains(query)
            return matchesFilter && matchesSearch
        }
        .enumerated()
        .sorted { left, right in
            let leftFavorite = favorites.contains(left.element.id)
            let rightFavorite = favorites.contains(right.element.id)
            if leftFavorite != rightFavorite { return leftFavorite }
            return left.offset < right.offset
        }
        .map(\.element)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            AppPanelHeader(icon: "cpu", title: "Modelos",
                           subtitle: "Modelos atuais verificados — gratuitos primeiro. A lista conferida fica guardada e reabrir mostra a mesma lista; a atualização roda em segundo plano. Em Local, os modelos instalados no Ollama deste Mac.",
                           onClose: onClose)
            TextField("Buscar modelo, provedor…", text: $search)
                .textFieldStyle(AppTextFieldStyle())
            HStack(spacing: 6) {
                ForEach(["Todos", "Favoritos", "Grátis", "Texto", "Imagem", "Local"], id: \.self) { option in
                    Button(option) { filter = option }
                        .buttonStyle(ChromeButton(primary: filter == option))
                }
            }
            if checkingCatalog {
                Text("Conferindo o catálogo real dos provedores pela primeira vez…")
                    .font(.system(size: 11)).foregroundStyle(Theme.muted)
            } else if !catalogStatusLine.isEmpty {
                Text(catalogStatusLine)
                    .font(.system(size: 11)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if filter == "Local" {
                HStack(spacing: 8) {
                    Text(localStatus)
                        .font(.system(size: 11)).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button {
                        Task { await loadLocalModels() }
                    } label: {
                        Label(loadingLocalModels ? "Procurando…" : "Atualizar",
                              systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(ChromeButton())
                    .disabled(loadingLocalModels)
                }
            }
            if !notice.isEmpty {
                Text(notice).font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if checkingCatalog {
                // Sem lista guardada ainda: não mostra a lista sem
                // conferência para trocar segundos depois.
                VStack(alignment: .leading, spacing: 8) {
                    Text("Conferindo o catálogo real de cada provedor…")
                        .font(.system(size: 13, weight: .semibold))
                    Text("Isso acontece só na primeira abertura. A lista conferida fica guardada e as próximas aberturas já mostram a lista certa, atualizando em segundo plano.")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                ThinScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(filtered) { model in
                            card(model)
                        }
                        if filtered.isEmpty {
                            Text(filter == "Local"
                                 ? (loadingLocalModels
                                    ? "Procurando modelos instalados neste Mac…"
                                    : "Nenhum modelo local para mostrar. Veja o aviso acima.")
                                 : filter == "Favoritos"
                                    ? "Nenhum modelo favoritado ainda. Toque na estrela de um modelo para ele aparecer aqui."
                                    : "Nenhum modelo com esse filtro.")
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.muted)
                        }
                    }
                }
            }
        }
        .padding(18)
        .frame(width: 560)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .appPanel()
        .task { await refreshCatalogAndLocal() }
    }

    /// Fora do catálogo, sem contar os locais fixos antigos da
    /// biblioteca (substituídos pelos instalados na máquina).
    private var removedCatalogCount: Int {
        availability.filter {
            !$0.value && !$0.key.hasPrefix(ModelProvider.ollama.rawValue + "|")
        }.count
    }

    /// Busca de novo o catálogo real e os locais, sem apagar a
    /// lista guardada da tela: provedor que não respondeu mantém
    /// o veredito guardado, e o resultado vira a nova lista
    /// permanente. Fechar e reabrir nunca volta à lista antiga.
    @MainActor
    private func refreshCatalogAndLocal() async {
        refreshingCatalog = true
        async let catalog = store.catalogAvailability()
        await loadLocalModels()
        let fresh = await catalog
        var merged = availability
        for (id, present) in fresh { merged[id] = present }
        let ollamaPrefix = ModelProvider.ollama.rawValue + "|"
        merged = merged.filter { !$0.key.hasPrefix(ollamaPrefix) }
        for model in localModels { merged[model.id] = true }
        availability = Self.pruned(merged)
        checkingCatalog = false
        refreshingCatalog = false
        saveCatalogCache()
    }

    /// Lê os modelos instalados no Ollama local (127.0.0.1:11434)
    /// e monta os cartões do filtro Local, com as mesmas ações
    /// dos outros modelos: testar, adicionar a um agente e criar
    /// agente. Ollama fechado ou sem modelo vira aviso claro,
    /// nunca lista vazia sem explicação.
    @MainActor
    private func loadLocalModels() async {
        loadingLocalModels = true
        do {
            let found = try await ModelClient.ollamaModels(
                endpoint: ModelProvider.ollama.defaultEndpoint)
            localModels = found.map(Self.localCatalogModel)
            for model in localModels { availability[model.id] = true }
            localStatus = found.isEmpty
                ? "O Ollama respondeu, mas não há modelo instalado neste Mac."
                : "\(found.count) modelo(s) instalado(s) neste Mac pelo Ollama."
            saveLocalCache()
        } catch {
            // Ollama fechado não apaga a lista: fica a última
            // guardada, com o aviso claro por cima.
            localStatus = localModels.isEmpty
                ? "Não consegui falar com o Ollama neste Mac (127.0.0.1:11434). Abra o Ollama e toque em Atualizar."
                : "Não consegui falar com o Ollama agora; mostrando a última lista guardada deste Mac. Abra o Ollama e toque em Atualizar."
            saveLocalCache()
        }
        loadingLocalModels = false
    }

    @ViewBuilder
    private func card(_ model: CatalogModel) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
            Button {
                expandedID = expandedID == model.id ? nil : model.id
                agentName = ""
                keyDraft = ""
                accountDraft = ""
                targetAgentID = store.actors.first?.id
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(model.name).font(.system(size: 13, weight: .bold))
                        badge(model.isFree ? "Grátis" : "Pago",
                              color: model.isFree ? Theme.accent : Theme.gold)
                        badge(model.kind.rawValue, color: Theme.muted)
                        if model.isLocal { badge("Local", color: Theme.muted) }
                        if model.isLocal {
                            badge("Instalado ✓", color: Theme.accent)
                        } else if availability[model.id] == true {
                            badge("No catálogo ✓", color: Theme.accent)
                        } else if !checkingCatalog {
                            badge("Não conferido", color: Theme.gold)
                        }
                        Spacer()
                        Image(systemName: expandedID == model.id ? "chevron.up" : "chevron.down")
                            .foregroundStyle(Theme.muted)
                    }
                    Text("\(model.provider.rawValue) · \(model.modelID)")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Theme.muted)
                    Text(model.summary).font(.system(size: 12))
                        .foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.leading)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button {
                toggleFavorite(model)
            } label: {
                Image(systemName: isFavorite(model) ? "star.fill" : "star")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(isFavorite(model) ? Theme.gold : Theme.muted)
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(isFavorite(model) ? "Remover dos favoritos" : "Favoritar modelo")
            .accessibilityLabel(isFavorite(model) ? "Remover \(model.name) dos favoritos" : "Favoritar \(model.name)")
            }
            if expandedID == model.id {
                actions(model)
            }
        }
        .appCard()
    }

    private func badge(_ text: String, color: Color) -> some View {
        Text(text).font(.system(size: 10, weight: .bold))
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(color.opacity(0.16), in: Capsule())
            .foregroundStyle(color)
    }

    @ViewBuilder
    private func actions(_ model: CatalogModel) -> some View {
        Divider().overlay(Theme.line)
        if model.provider.needsAPIKey {
            HStack(spacing: 8) {
                SecureField(model.provider == .cloudflareWorkersAI
                            ? "Cole o token da Cloudflare (vai ao cofre, sem senha)"
                            : "Cole a chave aqui (vai ao cofre, sem senha)", text: $keyDraft)
                    .textFieldStyle(AppTextFieldStyle())
                PegarChaveButton(provider: model.provider, endpoint: model.provider.defaultEndpoint)
            }
            if model.provider == .cloudflareWorkersAI {
                TextField("Account ID da Cloudflare (fica no endpoint do cadastro)", text: $accountDraft)
                    .textFieldStyle(AppTextFieldStyle())
                Text("Workers AI pede os dois: token com permissão Workers AI e o Account ID da conta. A imagem gerada salva no Drive dos agentes, como nos outros modelos.")
                    .font(.system(size: 11)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else if model.provider == .pollinations {
            Text("Sem conta e sem chave: gera direto e salva no Drive dos agentes. Tier grátis anônimo: 768×768, logo pequeno no canto e ritmo lento.")
                .font(.system(size: 11)).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            Text("Sem chave: modelo instalado neste Mac, roda local pelo Ollama.")
                .font(.system(size: 11)).foregroundStyle(Theme.muted)
        }
        HStack(spacing: 8) {
            Button {
                testingID = model.id
                testResults[model.id] = "Testando…"
                Task {
                    let result = await store.testCatalogModel(model, pastedKey: keyDraft,
                                                              accountID: accountDraft)
                    testResults[model.id] = result
                    testingID = nil
                }
            } label: {
                Label(testingID == model.id ? "Testando…" : "Testar neste modelo",
                      systemImage: "stethoscope")
            }
            .buttonStyle(ChromeButton())
            .disabled(testingID != nil)
            if let result = testResults[model.id] {
                Text(result).font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(result.hasPrefix("Funcionando") || result.hasPrefix("Está no catálogo")
                                     ? Theme.accent : Theme.gold)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        HStack(spacing: 8) {
            TextField("Nome do novo agente (opcional)", text: $agentName)
                .textFieldStyle(AppTextFieldStyle())
            Button {
                let agent = store.createAgent(from: model, name: agentName, key: keyDraft,
                                              accountID: accountDraft)
                if model.provider == .cloudflareWorkersAI,
                   accountDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    notice = "Agente \(agent.name) criado com \(model.name). Falta o Account ID da Cloudflare (adicione de novo por aqui informando, ou edite o Endpoint nas configurações dele) e o token no cofre."
                } else if model.provider.needsAPIKey && keyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    notice = "Agente \(agent.name) criado com \(model.name). Falta colar a chave no cofre para ele responder."
                } else {
                    notice = "Agente \(agent.name) criado com \(model.name), já ativo."
                }
                keyDraft = ""
                accountDraft = ""
                agentName = ""
            } label: { Label("Criar agente com este modelo", systemImage: "person.badge.plus") }
            .buttonStyle(ChromeButton(primary: true))
        }
        if !store.actors.isEmpty {
            HStack(spacing: 8) {
                Picker("Agente", selection: $targetAgentID) {
                    ForEach(store.actors) { actor in
                        Text(actor.agent.name).tag(Optional(actor.id))
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 200)
                Button {
                    guard let targetAgentID,
                          let target = store.actors.first(where: { $0.id == targetAgentID }) else { return }
                    store.addCatalogModel(model, to: targetAgentID, key: keyDraft, activate: true,
                                          accountID: accountDraft)
                    notice = model.provider == .cloudflareWorkersAI
                        && accountDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ? "\(model.name) adicionado e ativado em \(target.agent.name). Falta o Account ID da Cloudflare no Endpoint e o token no cofre."
                        : "\(model.name) adicionado e ativado em \(target.agent.name)."
                    keyDraft = ""
                    accountDraft = ""
                } label: { Label("Adicionar a este agente", systemImage: "plus.circle") }
                .buttonStyle(ChromeButton())
            }
        }
    }
}


// MARK: - Tela Cérebro: grafo do cofre Obsidian integrado
//
// Clique em Cérebro abre, no tamanho do notebook do Diretor,
// APENAS o grafo conectado das notas do cofre (empresa no
// centro, agentes, habilidades, episódios, fatos, decisões,
// regras e skills), com nós clicáveis abrindo a nota. Botão
// abre o mesmo cofre no Obsidian, se instalado.

struct BrainGraphView: View {
    @ObservedObject var store: OfficeStore
    var onClose: () -> Void

    @State private var notes: [BrainNote] = []
    @State private var health = BrainHealth()
    @State private var selectedID: String?
    @State private var positions: [String: CGPoint] = [:]
    @State private var zoom: CGFloat = 1
    @State private var pan: CGSize = .zero
    @State private var showEpisodes = true

    private var visibleNotes: [BrainNote] {
        showEpisodes ? notes
            : notes.filter { $0.tipo != "episodio" }
    }

    private func color(for tipo: String) -> Color {
        switch tipo {
        case "empresa": return Color(hex: 0x7CD6BD)
        case "agente": return Color(hex: 0x4A9EFF)
        case "habilidade": return Color(hex: 0xE8C15A)
        case "episodio": return Color(hex: 0x77879B)
        case "fato": return Color(hex: 0x38C6D9)
        case "decisao": return Color(hex: 0xF28C38)
        case "regra": return Color(hex: 0xE85D5D)
        case "skill": return Color(hex: 0xA06BFF)
        default: return Theme.muted
        }
    }

    private func reload() {
        store.ensureBrainVault()
        notes = store.brainParseNotes()
        health = store.brainHealth()
        layout()
    }

    /// Layout de forças determinístico: empresa no centro,
    /// repulsão entre nós e molas nos links. Sem física
    /// infinita: 140 passos e para.
    private func layout() {
        let list = visibleNotes
        guard !list.isEmpty else { positions = [:]; return }
        var pos: [String: CGPoint] = [:]
        for (index, note) in list.enumerated() {
            if note.id == "00-empresa" {
                pos[note.id] = .zero
            } else {
                let angle = Double(index) * 2.39996
                let radius = 90.0 + Double(index % 7) * 42.0
                pos[note.id] = CGPoint(
                    x: cos(angle) * radius, y: sin(angle) * radius)
            }
        }
        let ids = Set(list.map(\.id))
        var edges: [(String, String)] = []
        for note in list {
            for link in note.links
            where ids.contains(link) && link != note.id {
                edges.append((note.id, link))
            }
        }
        for _ in 0..<140 {
            var force: [String: CGPoint] = [:]
            for a in list {
                var fx = 0.0, fy = 0.0
                let pa = pos[a.id] ?? .zero
                for b in list where b.id != a.id {
                    let pb = pos[b.id] ?? .zero
                    var dx = pa.x - pb.x
                    var dy = pa.y - pb.y
                    var dist = sqrt(dx * dx + dy * dy)
                    if dist < 1 { dx = 1; dy = 0; dist = 1 }
                    let push = 2600.0 / (dist * dist)
                    fx += dx / dist * push
                    fy += dy / dist * push
                }
                // Gravidade leve para o centro: nada foge solto.
                fx -= pa.x * 0.012
                fy -= pa.y * 0.012
                force[a.id] = CGPoint(x: fx, y: fy)
            }
            for (a, b) in edges {
                guard let pa = pos[a], let pb = pos[b] else { continue }
                let dx = pb.x - pa.x
                let dy = pb.y - pa.y
                let dist = max(sqrt(dx * dx + dy * dy), 1)
                let pull = (dist - 120) * 0.02
                let ux = dx / dist * pull
                let uy = dy / dist * pull
                if a != "00-empresa" {
                    force[a] = CGPoint(
                        x: (force[a]?.x ?? 0) + ux,
                        y: (force[a]?.y ?? 0) + uy)
                }
                if b != "00-empresa" {
                    force[b] = CGPoint(
                        x: (force[b]?.x ?? 0) - ux,
                        y: (force[b]?.y ?? 0) - uy)
                }
            }
            for note in list where note.id != "00-empresa" {
                let p = pos[note.id] ?? .zero
                let f = force[note.id] ?? .zero
                pos[note.id] = CGPoint(
                    x: p.x + max(-14, min(14, f.x)),
                    y: p.y + max(-14, min(14, f.y)))
            }
        }
        positions = pos
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "brain.head.profile")
                    .foregroundStyle(Theme.accent)
                    .font(.system(size: 18, weight: .bold))
                VStack(alignment: .leading, spacing: 1) {
                    Text("Cérebro")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(Theme.text)
                    Text("\(store.companyName) · \(health.label) · reserva interna (Obsidian não encontrado)")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.muted)
                        .lineLimit(1)
                }
                Spacer()
                Toggle("Episódios", isOn: $showEpisodes)
                    .toggleStyle(.switch).controlSize(.small)
                    .font(.system(size: 11))
                    .onChange(of: showEpisodes) { _, _ in layout() }
                Button("Consolidar") {
                    health = store.brainConsolidate()
                    notes = store.brainParseNotes()
                    layout()
                }
                .buttonStyle(ChromeButton())
                .help("Lint do grafo, compactação de episódios e índice")
                Button("Abrir no Obsidian") {
                    store.openBrainInObsidian()
                }
                .buttonStyle(ChromeButton())
                .help("Abre o grafo deste cofre no Obsidian de verdade")
                Button { onClose() } label: {
                    Image(systemName: "xmark.circle.fill")
                }
                .buttonStyle(.plain).foregroundStyle(Theme.muted)
                .help("Fechar o Cérebro")
            }
            Text(health.vaultPath)
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(Theme.muted)
                .lineLimit(1).truncationMode(.middle)
            GeometryReader { geo in
                ZStack {
                    RoundedRectangle(cornerRadius: 14)
                        .fill(Color(hex: 0x0C141B))
                        .overlay(RoundedRectangle(cornerRadius: 14)
                            .stroke(Theme.line, lineWidth: 1))
                    Canvas { context, size in
                        let center = CGPoint(
                            x: size.width / 2 + pan.width,
                            y: size.height / 2 + pan.height)
                        func point(_ id: String) -> CGPoint? {
                            guard let p = positions[id] else {
                                return nil
                            }
                            return CGPoint(
                                x: center.x + p.x * zoom,
                                y: center.y + p.y * zoom)
                        }
                        let ids = Set(visibleNotes.map(\.id))
                        for note in visibleNotes {
                            guard let a = point(note.id) else {
                                continue
                            }
                            for link in note.links
                            where ids.contains(link) {
                                guard let b = point(link) else {
                                    continue
                                }
                                var path = Path()
                                path.move(to: a)
                                path.addLine(to: b)
                                context.stroke(
                                    path,
                                    with: .color(Theme.accent
                                        .opacity(0.28)),
                                    lineWidth: 1)
                            }
                        }
                        for note in visibleNotes {
                            guard let p = point(note.id) else {
                                continue
                            }
                            let radius: CGFloat = note.id == "00-empresa"
                                ? 15 : note.tipo == "agente" ? 11 : 7
                            let rect = CGRect(
                                x: p.x - radius, y: p.y - radius,
                                width: radius * 2, height: radius * 2)
                            context.fill(
                                Path(ellipseIn: rect),
                                with: .color(color(for: note.tipo)
                                    .opacity(note.status == "candidata"
                                             ? 0.45 : 0.95)))
                            if note.id == selectedID {
                                context.stroke(
                                    Path(ellipseIn: rect.insetBy(
                                        dx: -4, dy: -4)),
                                    with: .color(.white), lineWidth: 1.6)
                            }
                            let label = Text(
                                String(note.titulo.prefix(26)))
                                .font(.system(
                                    size: note.tipo == "agente"
                                        || note.id == "00-empresa"
                                        ? 11 : 9,
                                    weight: note.tipo == "agente"
                                        ? .bold : .regular))
                                .foregroundStyle(Theme.text)
                            context.draw(
                                label,
                                at: CGPoint(
                                    x: p.x, y: p.y + radius + 8),
                                anchor: .center)
                        }
                    }
                    .gesture(DragGesture().onChanged { value in
                        pan = value.translation
                    })
                    .onTapGesture { location in
                        let center = CGPoint(
                            x: geo.size.width / 2 + pan.width,
                            y: geo.size.height / 2 + pan.height)
                        var best: (String, CGFloat)?
                        for note in visibleNotes {
                            guard let p = positions[note.id]
                            else { continue }
                            let screen = CGPoint(
                                x: center.x + p.x * zoom,
                                y: center.y + p.y * zoom)
                            let dist = hypot(
                                screen.x - location.x,
                                screen.y - location.y)
                            if dist < 26,
                               best == nil || dist < best!.1 {
                                best = (note.id, dist)
                            }
                        }
                        selectedID = best?.0
                    }
                    VStack {
                        Spacer()
                        HStack {
                            Spacer()
                            Button { zoom = max(0.4, zoom - 0.15) }
                                label: { Image(systemName: "minus") }
                                .buttonStyle(ChromeButton())
                            Button { zoom = min(2.4, zoom + 0.15) }
                                label: { Image(systemName: "plus") }
                                .buttonStyle(ChromeButton())
                        }
                    }
                    .padding(10)
                }
            }
            .frame(minHeight: 320)
            if let selectedID,
               let note = notes.first(where: { $0.id == selectedID }) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Circle().fill(color(for: note.tipo))
                            .frame(width: 10, height: 10)
                        Text(note.titulo)
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(Theme.text)
                        Text("\(note.tipo) · \(note.status)"
                             + (note.agenteNome.isEmpty
                                ? "" : " · \(note.agenteNome)"))
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.muted)
                        Spacer()
                        if note.id != "00-empresa"
                            && note.id != "indice" {
                            Button("Esquecer") {
                                store.brainForget(noteID: note.id)
                                self.selectedID = nil
                                reload()
                            }
                            .buttonStyle(ChromeButton())
                            .help("Apaga esta memória do cofre, do grafo e do índice")
                        }
                    }
                    Text(String(note.corpo
                        .trimmingCharacters(
                            in: .whitespacesAndNewlines)
                        .prefix(900)))
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.muted)
                        .lineLimit(6)
                        .fixedSize(horizontal: false, vertical: true)
                    if !note.links.isEmpty {
                        HStack(spacing: 6) {
                            Text("Liga em:")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(Theme.muted)
                            ForEach(note.links.prefix(8), id: \.self) {
                                link in
                                Button(link) { self.selectedID = link }
                                    .buttonStyle(ChromeButton())
                                    .font(.system(size: 10))
                            }
                        }
                    }
                }
                .padding(12)
                .background(Theme.panelLight,
                            in: RoundedRectangle(cornerRadius: 12))
            } else {
                Text("Clique num nó para abrir a nota. Empresa no centro; agentes, habilidades, episódios, fatos, decisões, regras e skills conectados — nada solto.")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.muted)
            }
        }
        .padding(18)
        .background(Theme.panel,
                    in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16)
            .stroke(Theme.line, lineWidth: 1))
        .onAppear { reload() }
    }
}
