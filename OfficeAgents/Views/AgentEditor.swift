import SwiftUI

/// Configurações individuais de um agente: modelos dele (adicionar manualmente,
/// principalmente web), modelo ativo, rotinas e permissões concedidas.
/// Nada aqui vale para os outros agentes.
struct AgentEditor: View {
    let agent: Agent?
    /// Salas desta empresa: obrigatórias + módulos escolhidos.
    var roomOptions: [RoomOption] = [RoomOption(id: "principal",
                                                label: "Escritório principal",
                                                room: .principal, roomID: nil)]
    /// Colegas e APIs da empresa, só para nomear as permissões
    /// "permitir para sempre" em português claro (sem código interno).
    var colleagues: [Agent] = []
    var apis: [ExternalAPIConfig] = []
    let onSave: (Agent) -> Void
    let onCancel: () -> Void

    @State private var name: String
    @State private var role: AgentRole
    @State private var appearance: Int
    @State private var identityColorIndex: Int
    @State private var declaredFunction: String
    @State private var roomKey: String
    @State private var canUseBrowser: Bool
    @State private var isCEO: Bool
    @State private var instructions: String
    @State private var models: [AgentModelConfig]
    @State private var activeModelID: UUID?
    /// Default em edição: ativar ou adicionar modelo o redefine;
    /// promoção automática na reconexão, não.
    @State private var defaultModelID: UUID?
    @State private var routines: [AgentRoutine]
    @State private var allowedActions: [String]

    // Formulário "Adicionar modelo manualmente"
    @State private var newProvider: ModelProvider = .openAI
    @State private var newKind: ModelKind = .text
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
    @State private var keysVersion = 0
    @State private var imageTestMessage: [UUID: String] = [:]
    @State private var imageTesting: Set<UUID> = []
    /// Mesmo favorito da tela de Modelos: favoritar aqui faz o
    /// modelo aparecer em Favoritos lá, e vice-versa.
    @AppStorage("favoriteCatalogModels") private var favoriteIDsRaw = ""

    private func favoriteID(for model: AgentModelConfig) -> String {
        model.provider.rawValue + "|" + model.modelID
    }

    private func isFavorite(_ model: AgentModelConfig) -> Bool {
        favoriteIDsRaw.split(separator: "\n").contains { String($0) == favoriteID(for: model) }
    }

    private func toggleFavorite(_ model: AgentModelConfig) {
        var ids = Set(favoriteIDsRaw.split(separator: "\n").map(String.init))
        let id = favoriteID(for: model)
        if ids.contains(id) { ids.remove(id) } else { ids.insert(id) }
        favoriteIDsRaw = ids.sorted().joined(separator: "\n")
    }

    // Formulário de rotina
    @State private var routineTitle = ""
    @State private var routineInstruction = ""
    @State private var routineInterval = "0"

    init(agent: Agent?, roomOptions: [RoomOption] = [],
         colleagues: [Agent] = [], apis: [ExternalAPIConfig] = [],
         onSave: @escaping (Agent) -> Void, onCancel: @escaping () -> Void) {
        self.agent = agent
        if !roomOptions.isEmpty { self.roomOptions = roomOptions }
        self.colleagues = colleagues
        self.apis = apis
        self.onSave = onSave; self.onCancel = onCancel
        _name = State(initialValue: agent?.name ?? "")
        _role = State(initialValue: agent?.role ?? .developer)
        _appearance = State(initialValue: agent?.appearance ?? AgentAppearanceStyle.defaultIndex(for: agent?.role ?? .developer))
        _identityColorIndex = State(initialValue: agent?.identityColorIndex ?? 0)
        _declaredFunction = State(initialValue: agent?.declaredFunction ?? "")
        _roomKey = State(initialValue: AgentEditor.roomKey(for: agent, options: roomOptions))
        _canUseBrowser = State(initialValue: agent?.canUseBrowser ?? false)
        _isCEO = State(initialValue: agent?.isCEO ?? false)
        _instructions = State(initialValue: agent?.instructions ?? "")
        _models = State(initialValue: agent?.models ?? [])
        _activeModelID = State(initialValue: agent?.activeModelID)
        _defaultModelID = State(initialValue: agent?.defaultModel?.id)
        _routines = State(initialValue: agent?.routines ?? [])
        _allowedActions = State(initialValue: agent?.allowedActions ?? [])
    }

    private var cleanName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var cleanModelID: String { newModelID.trimmingCharacters(in: .whitespacesAndNewlines) }

    private static func roomKey(for agent: Agent?, options: [RoomOption]) -> String {
        guard let agent else { return "principal" }
        if agent.isCEO || agent.room == .ceo { return "ceo" }
        if let roomID = agent.roomID,
           options.contains(where: { $0.roomID == roomID }) {
            return "room:\(roomID.uuidString)"
        }
        if agent.room.isOptionalModule,
           let option = options.first(where: { $0.room == agent.room && $0.roomID != nil }) {
            return option.id
        }
        return agent.room == .ti ? "ti" : "principal"
    }

    /// Cor de identidade em edição: a borda do painel acompanha a
    /// cor do agente, igual à tela de detalhes.
    private var identityColor: Color {
        Color(hex: AgentIdentityColor.color(identityColorIndex).hex)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                AgentAvatar(appearance: appearance,
                            identityColor: AgentIdentityColor.color(identityColorIndex).hex)
                VStack(alignment: .leading, spacing: 2) {
                    Text(cleanName.isEmpty ? (agent?.name ?? "Novo agente") : cleanName)
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                        .lineLimit(1)
                    Text(agent == nil ? "Configurações do novo agente" : "Configurações do agente")
                        .font(.system(size: 11)).foregroundStyle(Theme.muted)
                }
                Spacer()
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(identityColor)
                    .frame(width: 28, height: 28)
                    .background(identityColor.opacity(0.22),
                                in: RoundedRectangle(cornerRadius: 7))
                Button(action: onCancel) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 17)).foregroundStyle(Theme.muted)
                }
                .buttonStyle(.plain)
                .help("Fechar configurações")
                .accessibilityLabel("Fechar configurações")
            }
            .padding(.horizontal, 24).padding(.top, 20).padding(.bottom, 10)
            Text("Tudo nesta tela vale só para este agente. Sem modelo ativo, ele fica vazio e ocioso.")
                .font(.system(size: 11)).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 24).padding(.bottom, 12)
            ThinScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    identitySection.appCard()
                    modelsSection.appCard()
                    addModelSection.appCard()
                    routinesSection.appCard()
                    permissionsSection.appCard()
                }
                .padding(.horizontal, 24).padding(.bottom, 18)
            }
            Divider()
            HStack {
                Spacer()
                Button("Cancelar", action: onCancel).buttonStyle(ChromeButton()).keyboardShortcut(.cancelAction)
                Button(agent == nil ? "Criar agente" : "Salvar configurações") { save() }.buttonStyle(ChromeButton(primary: true))
                    .keyboardShortcut(.defaultAction)
                    .disabled(cleanName.isEmpty)
            }
            .padding(.horizontal, 24).padding(.vertical, 14)
        }
        .frame(width: 560)
        .frame(maxHeight: .infinity)
        .background(Theme.panel.opacity(0.97), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14)
            .stroke(identityColor.opacity(0.75), lineWidth: 1.5))
        .shadow(color: .black.opacity(0.45), radius: 18, y: 8)
        .foregroundStyle(Theme.text)
        .tint(Theme.accent)
        .preferredColorScheme(.dark)
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text).font(.system(size: 13, weight: .bold))
    }

    private func fieldLabel(_ text: String) -> some View {
        Text(text).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.muted)
    }

    private var identitySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Agente")
            // Navegador e CEO lado a lado, descrições curtas.
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 5) {
                    Toggle("Pode usar o navegador", isOn: $canUseBrowser)
                        .font(.system(size: 14, weight: .semibold))
                    Text("Abre abas próprias no navegador interno, com sua autorização por ação.")
                        .font(.system(size: 11)).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.white.opacity(0.14), lineWidth: 1))
                VStack(alignment: .leading, spacing: 5) {
                    Toggle("É o CEO da empresa", isOn: $isCEO)
                        .font(.system(size: 14, weight: .semibold))
                        .onChange(of: isCEO) { _, value in
                            roomKey = value ? "ceo" : (roomKey == "ceo" ? "principal" : roomKey)
                        }
                    Text("Só um por empresa; marcar transfere o cargo.")
                        .font(.system(size: 11)).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.white.opacity(0.14), lineWidth: 1))
            }
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 5) {
                    fieldLabel("Nome")
                    TextField("Nome do agente", text: $name).textFieldStyle(AppTextFieldStyle())
                }
                .frame(maxWidth: .infinity)
                VStack(alignment: .leading, spacing: 5) {
                    fieldLabel("Função")
                    TextField("ex.: Designer", text: $declaredFunction)
                        .textFieldStyle(AppTextFieldStyle())
                }
                .frame(maxWidth: .infinity)
                VStack(alignment: .leading, spacing: 5) {
                    fieldLabel("Sala")
                    Picker("Sala", selection: $roomKey) {
                        ForEach(roomOptions) { option in
                            Text(option.label).tag(option.id)
                        }
                    }
                    .pickerStyle(.menu).labelsHidden().frame(maxWidth: .infinity)
                    Text("Gerencie em Setores.")
                        .font(.system(size: 11)).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity)
            }
            VStack(alignment: .leading, spacing: 6) {
                fieldLabel("Estilo do bonequinho")
                // Bonequinhos numa linha só, sem nomes: 4 masculinos e 4 femininos.
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(52), spacing: 8), count: 8),
                          alignment: .leading, spacing: 8) {
                    ForEach(AgentAppearanceStyle.pickerIndices, id: \.self) { index in
                        Button { appearance = index } label: {
                            AppearancePreview(style: AgentAppearanceStyle.style(index), identityColor: AgentIdentityColor.color(identityColorIndex).hex)
                                .frame(width: 48, height: 48)
                                .background(Color.white.opacity(appearance == index ? 0.16 : 0.05),
                                            in: RoundedRectangle(cornerRadius: 9))
                                .overlay(RoundedRectangle(cornerRadius: 9)
                                    .stroke(appearance == index ? Color.accentColor : Color.white.opacity(0.14),
                                            lineWidth: appearance == index ? 2 : 1))
                        }
                        .buttonStyle(.plain)
                        .help(appearance == index ? "Estilo atual" : "Usar este estilo")
                    }
                }
                Text("A função exibida ao lado do nome é a que você digitar acima; o estilo só muda o bonequinho.")
                    .font(.system(size: 11)).foregroundStyle(Theme.muted)
            }
            VStack(alignment: .leading, spacing: 6) {
                fieldLabel("Cor do agente")
                // Identidade de cor: a paleta inteira do agente segue
                // esta cor (barra lateral, bonequinho, balão, aba).
                HStack(spacing: 8) {
                    ForEach(AgentIdentityColor.palette.indices, id: \.self) { index in
                        Button { identityColorIndex = index } label: {
                            Circle().fill(Color(hex: AgentIdentityColor.palette[index].hex))
                                .frame(width: 26, height: 26)
                                .overlay(Circle().stroke(Color.white.opacity(identityColorIndex == index ? 0.95 : 0.25),
                                                         lineWidth: identityColorIndex == index ? 2.5 : 1))
                        }
                        .buttonStyle(.plain)
                        .help(AgentIdentityColor.palette[index].name)
                    }
                }
                Text("Cor atual: \(AgentIdentityColor.color(identityColorIndex).name). É a cor deste agente em todo o escritório.")
                    .font(.system(size: 11)).foregroundStyle(Theme.muted)
            }
            VStack(alignment: .leading, spacing: 5) {
                fieldLabel("Instruções permanentes (opcional)")
                MultilineTextField(placeholder: "Como o agente deve se comportar?",
                                   text: $instructions, minLines: 2, maxLines: 4)
            }
        }
    }

    private var modelsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Modelos deste agente")
            if models.isEmpty {
                Text("Nenhum modelo cadastrado. Adicione um modelo manualmente abaixo — web ou local — e ative para este agente começar a agir.")
                    .font(.system(size: 12)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(models) { model in
                HStack(spacing: 10) {
                    Image(systemName: model.provider == .ollama ? "desktopcomputer" : "globe")
                        .foregroundStyle(Theme.muted)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.displayName).font(.system(size: 13, weight: .semibold))
                        Text("\(model.provider.rawValue) · \(model.modelID) · \(model.effectiveKind.rawValue)\(model.provider.needsAPIKey && pendingKeys[model.id] == nil && !KeychainStore.hasUsableKey(for: model.id) ? " · SEM CHAVE NO COFRE" : "")")
                            .font(.system(size: 11)).foregroundStyle(Theme.muted).lineLimit(1)
                    }
                    Spacer()
                    if model.effectiveKind == .image {
                        Button(imageTesting.contains(model.id) ? "Testando…" : "Testar modelo") {
                            testImageModel(model)
                        }
                        .font(.system(size: 11))
                        .disabled(imageTesting.contains(model.id))
                        .help("Faz a menor geração possível para provar que o modelo funciona (gasta uma geração mínima, só ao tocar)")
                    }
                    Button(model.effectiveKind == .image ? "Imagem" : "Texto") {
                        if let index = models.firstIndex(where: { $0.id == model.id }) {
                            models[index].kind = model.effectiveKind == .image ? .text : .image
                        }
                    }
                    .font(.system(size: 11))
                    .help("Alternar tipo do modelo: texto ou geração de imagem")
                    if defaultModelID == model.id {
                        Text("DEFAULT")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(Theme.gold.opacity(0.25), in: Capsule())
                            .help("Modelo default: se o modelo em uso cair, a reconexão recomeça por ele, seguindo a sequência da lista")
                    }
                    if activeModelID == model.id {
                        Text("ATIVO")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(Color.green.opacity(0.25), in: Capsule())
                    } else {
                        Button("Ativar") {
                            activeModelID = model.id
                            defaultModelID = model.id
                        }
                    }
                    if model.provider != .simulated {
                        Button { toggleFavorite(model) } label: {
                            Image(systemName: isFavorite(model) ? "star.fill" : "star")
                                .foregroundStyle(isFavorite(model) ? Theme.gold : Theme.muted)
                        }
                        .help(isFavorite(model) ? "Remover dos favoritos" : "Favoritar modelo (vai para Favoritos na tela de Modelos)")
                        .accessibilityLabel(isFavorite(model) ? "Remover \(model.displayName) dos favoritos" : "Favoritar \(model.displayName)")
                    }
                    Button {
                        models.removeAll { $0.id == model.id }
                        removedModelIDs.append(model.id)
                        pendingKeys[model.id] = nil
                        if activeModelID == model.id { activeModelID = nil }
                        if defaultModelID == model.id {
                            defaultModelID = activeModelID ?? models.last?.id
                        }
                    } label: { Image(systemName: "trash") }
                    .help("Remover este modelo do agente")
                }
                .padding(10)
                .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 9))
                if let message = imageTestMessage[model.id] {
                    Text(message).font(.system(size: 11))
                        .foregroundStyle(message.hasPrefix("✓") ? Color.green : Color.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if let active = models.first(where: { $0.id == activeModelID }),
               active.provider.needsAPIKey,
               pendingKeys[active.id] == nil,
               !KeychainStore.hasUsableKey(for: active.id) {
                HStack(spacing: 10) {
                    Image(systemName: "key.slash.fill").foregroundStyle(.orange)
                    Text("O modelo ativo está sem chave no cofre e não vai responder. Cole a chave em \"Colar chaves no cofre\" no aviso da tela principal, ou recadastre a chave adicionando o modelo de novo abaixo.")
                        .font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                }
                .padding(10)
                .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 9))
                .id(keysVersion)
            }
            if activeModelID != nil {
                Button("Desativar modelo (agente volta a ficar ocioso)") { activeModelID = nil }
                    .font(.system(size: 12))
            }
        }
    }

    /// Teste real mínimo do modelo de imagem, só ao tocar: menor
    /// geração possível, resultado claro sem internar ninguém.
    private func testImageModel(_ model: AgentModelConfig) {
        if let pending = pendingKeys[model.id], !pending.isEmpty {
            KeychainStore.save(pending, for: model.id)
            pendingKeys[model.id] = nil
        }
        imageTesting.insert(model.id)
        imageTestMessage[model.id] = "Testando \(model.modelID) com a menor geração possível…"
        Task {
            do {
                let bytes = try await ModelClient.generateImage(
                    model: model,
                    prompt: "a simple blue circle on a white background",
                    test: true)
                await MainActor.run {
                    imageTesting.remove(model.id)
                    imageTestMessage[model.id] =
                        "✓ Funcionando: \(model.modelID) gerou a imagem de teste (\(bytes.count / 1024) KB)."
                }
            } catch {
                await MainActor.run {
                    imageTesting.remove(model.id)
                    imageTestMessage[model.id] =
                        "✗ Não funcionou: \(error.localizedDescription)"
                }
            }
        }
    }

    private var addModelSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Adicionar modelo manualmente")
            Text("Principalmente para modelos web: escolha o provedor, digite o ID do modelo e a sua chave de API. A chave fica no cofre do app (Application Support, só do seu usuário), sem senha do macOS. Se faltar chave de um modelo já cadastrado, cole em «Colar chaves no cofre» no aviso da tela principal.")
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
                    TextField("ex.: Meu GPT", text: $newDisplayName).textFieldStyle(AppTextFieldStyle())
                }
            }
            VStack(alignment: .leading, spacing: 5) {
                fieldLabel("ID do modelo")
                TextField(newProvider.modelIDHint, text: $newModelID).textFieldStyle(AppTextFieldStyle())
                    .onChange(of: newModelID) { _, value in
                        // Modelo de imagem conhecido já entra como Imagem.
                        let probe = AgentModelConfig(displayName: "", provider: newProvider,
                                                     modelID: value, endpoint: "")
                        if probe.effectiveKind == .image { newKind = .image }
                    }
            }
            VStack(alignment: .leading, spacing: 5) {
                fieldLabel("Tipo do modelo")
                Picker("Tipo do modelo", selection: $newKind) {
                    ForEach(ModelKind.allCases) { kind in
                        Text(kind == .image ? "Imagem (gera imagens)" : "Texto (conversa e tarefas)")
                            .tag(kind)
                    }
                }
                .labelsHidden().pickerStyle(.segmented).frame(width: 340)
                Text("Modelo de imagem: a tarefa gera a imagem de verdade e salva na pasta do projeto, visível no botão Imagens.")
                    .font(.system(size: 11)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !newProvider.suggestedModelIDs.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    fieldLabel("Modelos sugeridos (toque para usar, ou digite o ID manualmente)")
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(newProvider.suggestedModelIDs, id: \.self) { model in
                                Button(model.contains("kontext") || model.contains("image-edit")
                                       ? model + " (edição — precisa de imagem)"
                                       : model) { newModelID = model }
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
                    fieldLabel(newProvider == .cloudflareWorkersAI
                               ? "Endpoint (troque SEU_ACCOUNT_ID pelo Account ID)"
                               : "Endpoint")
                    TextField("URL base do provedor", text: $newEndpoint).textFieldStyle(AppTextFieldStyle())
                    if newProvider == .cloudflareWorkersAI {
                        Text("Workers AI pede Account ID no endpoint e token com permissão Workers AI na chave abaixo. A imagem salva no Drive dos agentes.")
                            .font(.system(size: 11)).foregroundStyle(Theme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if newProvider == .pollinations {
                        Text("Pollinations Classic gera sem conta nem chave (768×768, logo pequeno no canto, ritmo lento no tier anônimo). A imagem salva no Drive dos agentes.")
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
                Toggle("Ativar para este agente ao adicionar", isOn: $activateOnAdd)
                    .font(.system(size: 12))
                Spacer()
                Button("Adicionar modelo") { addModel() }
                    .disabled(newProvider != .simulated && cleanModelID.isEmpty)
            }
        }
        .padding(14)
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 11))
    }

    private var routinesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Rotinas deste agente")
            Text("O orquestrador dispara a rotina no horário e chama o modelo ativo. Intervalo 0 = só pelo botão \"Executar agora\" na tela do agente.")
                .font(.system(size: 12)).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            ForEach($routines) { $routine in
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(routine.title).font(.system(size: 13, weight: .semibold))
                        Text("\(routine.scheduleLabel) · \(routine.instruction)")
                            .font(.system(size: 11)).foregroundStyle(Theme.muted).lineLimit(2)
                    }
                    Spacer()
                    Toggle("", isOn: $routine.isEnabled).labelsHidden()
                    Button {
                        routines.removeAll { $0.id == routine.id }
                    } label: { Image(systemName: "trash") }
                }
                .padding(10)
                .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 9))
            }
            VStack(alignment: .leading, spacing: 8) {
                TextField("Título da rotina", text: $routineTitle).textFieldStyle(AppTextFieldStyle())
                MultilineTextField(placeholder: "O que o agente deve fazer…",
                                   text: $routineInstruction, minLines: 2, maxLines: 4)
                HStack(spacing: 10) {
                    Text("Repetir a cada").font(.system(size: 12)).foregroundStyle(Theme.muted)
                    TextField("0", text: $routineInterval)
                        .textFieldStyle(AppTextFieldStyle()).frame(width: 60)
                    Text("minutos (0 = manual)").font(.system(size: 12)).foregroundStyle(Theme.muted)
                    Spacer()
                    Button("Adicionar rotina") {
                        let title = routineTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                        let instruction = routineInstruction.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !title.isEmpty, !instruction.isEmpty else { return }
                        routines.append(AgentRoutine(title: title, instruction: instruction,
                                                     intervalMinutes: max(0, Int(routineInterval) ?? 0)))
                        routineTitle = ""; routineInstruction = ""; routineInterval = "0"
                    }
                    .disabled(routineTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                              || routineInstruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private var permissionsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Permissões \"permitir para sempre\"")
            if !allowedActions.isEmpty {
                Text("O que está liberado para este agente fazer sem perguntar de novo. Revogar volta a pedir a sua autorização.")
                    .font(.system(size: 12)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if allowedActions.isEmpty {
                Text("Nenhuma. Antes de executar uma rotina, o app pergunta Permitir / Permitir para sempre / Negar.")
                    .font(.system(size: 12)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(allowedActions, id: \.self) { action in
                HStack {
                    Text(permissionLabel(action)).font(.system(size: 12))
                    Spacer()
                    Button("Revogar") { allowedActions.removeAll { $0 == action } }
                        .font(.system(size: 12))
                }
            }
        }
    }

    /// Título claro, em português, do que está liberado — nunca o
    /// código interno da permissão.
    private func permissionLabel(_ action: String) -> String {
        switch action {
        case "task:run":
            return "Executar tarefas adicionadas para este agente"
        case "action:browser", "browser:enable":
            return "Usar o navegador interno (abrir abas, ler, clicar e preencher)"
        case "browser:tab:flow":
            return "Usar a sua aba do Flow (leitura e ação)"
        case "action:browser-save":
            return "Salvar e baixar do navegador para o Drive dos agentes"
        case "action:save-file":
            return "Salvar arquivos e documentos no Drive dos agentes"
        case "action:open":
            return "Abrir endereço, aplicativo, arquivo ou pasta no Mac"
        case "action:generate-image":
            return "Gerar imagem com o modelo de imagem"
        case "action:terminal":
            return "Executar comando no Terminal do Mac"
        case "action:narrar":
            return "Gerar narração com a voz do Mac e salvar no Drive"
        case "action:musica":
            return "Buscar ou gerar música de fundo e salvar no Drive"
        case "action:hyperframes":
            return "Renderizar vídeo com HyperFrames e salvar no Drive"
        case "action:youtube-publish":
            return "Publicar vídeo no YouTube com a credencial do cofre"
        default:
            break
        }
        if action.hasPrefix("routine:") {
            if let id = UUID(uuidString: String(action.dropFirst("routine:".count))),
               let routine = routines.first(where: { $0.id == id }) {
                return "Executar a rotina \"\(routine.title)\""
            }
            return "Executar uma rotina deste agente"
        }
        if action.hasPrefix("action:help:") {
            if let id = UUID(uuidString: String(action.dropFirst("action:help:".count))),
               let colleague = colleagues.first(where: { $0.id == id }) {
                return "Pedir ajuda a \(colleague.name) (entra como tarefa na fila dele)"
            }
            return "Pedir ajuda a um colega (entra como tarefa na fila dele)"
        }
        if action.hasPrefix("action:api:") {
            if let id = UUID(uuidString: String(action.dropFirst("action:api:".count))),
               let api = apis.first(where: { $0.id == id }) {
                return "Chamar a API \(api.name)"
            }
            return "Chamar uma API vinculada a este agente"
        }
        if action.hasPrefix("action:computer:") {
            let kind = String(action.dropFirst("action:computer:".count))
            let labels: [String: String] = [
                "listar_pasta": "listar uma pasta",
                "ler_arquivo": "ler um arquivo",
                "criar_arquivo": "criar um arquivo",
                "editar_arquivo": "editar um arquivo",
                "criar_pasta": "criar uma pasta",
                "copiar": "copiar um arquivo",
                "mover": "mover ou renomear um arquivo",
                "lixeira": "mandar para a Lixeira do Mac"
            ]
            if let label = labels[kind] {
                return "No Mac: \(label)"
            }
            return "Agir em arquivos e pastas no Mac"
        }
        return "Permissão concedida antes (revogue se não reconhecer)"
    }

    private func addModel() {
        let display = newDisplayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let model = AgentModelConfig(
            displayName: display.isEmpty ? (newProvider == .simulated ? "Simulado" : cleanModelID) : display,
            provider: newProvider,
            modelID: newProvider == .simulated ? "simulado" : cleanModelID,
            endpoint: newEndpoint.trimmingCharacters(in: .whitespacesAndNewlines),
            kind: newProvider == .simulated ? .text : newKind
        )
        let key = newAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !key.isEmpty {
            pendingKeys[model.id] = key
        } else if newProvider.needsAPIKey,
                  let existing = models.first(where: { $0.provider == newProvider }),
                  let reused = pendingKeys[existing.id] ?? KeychainStore.load(for: existing.id),
                  !reused.isEmpty {
            // Reaproveita a chave do mesmo provedor já no cofre:
            // trocar de modelo não pede a chave de novo.
            pendingKeys[model.id] = reused
        }
        models.append(model)
        // Último adicionado pelo usuário vira o default.
        defaultModelID = model.id
        if activateOnAdd { activeModelID = model.id }
        newDisplayName = ""; newModelID = ""; newAPIKey = ""; newKind = .text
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
        var result = agent ?? Agent(name: cleanName, role: role)
        result.name = cleanName
        result.role = role
        result.appearance = appearance
        result.identityColorIndex = identityColorIndex
        result.declaredFunction = declaredFunction.trimmingCharacters(in: .whitespacesAndNewlines)
        result.instructions = instructions
        result.models = models
        result.activeModelID = activeModelID
        result.defaultModelID = models.contains { $0.id == defaultModelID }
            ? defaultModelID : (activeModelID ?? models.last?.id)
        result.routines = routines
        result.allowedActions = allowedActions
        if let option = roomOptions.first(where: { $0.id == roomKey }) {
            result.room = option.room
            result.roomID = option.roomID
        } else {
            result.room = .principal
            result.roomID = nil
        }
        result.canUseBrowser = canUseBrowser
        result.isCEO = isCEO
        for (modelID, key) in pendingKeys {
            KeychainStore.save(key, for: modelID)
        }
        for modelID in removedModelIDs where !models.contains(where: { $0.id == modelID }) {
            KeychainStore.delete(for: modelID)
        }
        onSave(result)
    }
}

/// Bonequinho desenhado para a grade de estilos (sem nome).
private struct AppearancePreview: View {
    let style: AgentAppearanceStyle
    var identityColor: UInt32? = nil
    var body: some View {
        Canvas { context, size in
            // Da cintura para cima, centralizado no ícone (y 0–24).
            let s = size.height / 24
            let offsetX = size.width / 2 - 12.5 * s
            func rect(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ hex: UInt32) {
                let color = Color(red: Double((hex >> 16) & 255) / 255,
                                  green: Double((hex >> 8) & 255) / 255,
                                  blue: Double(hex & 255) / 255)
                context.fill(Path(CGRect(x: offsetX + CGFloat(x) * s, y: CGFloat(y) * s,
                                         width: CGFloat(w) * s, height: CGFloat(h) * s)),
                             with: .color(color))
            }
            rect(8, 23, 4, 6, style.pants); rect(13, 23, 4, 6, style.pants)
            rect(7, 28, 5, 2, 0x24303E); rect(13, 28, 5, 2, 0x24303E)
            if style.female { rect(6, 20, 13, 5, (identityColor ?? style.shirt)); rect(7, 24, 11, 2, (identityColor ?? style.shirt)) }
            rect(7, 15, 11, 10, 0x304253)
            rect(8, 15, 9, 8, (identityColor ?? style.shirt))
            rect(9, 16, 2, 5, 0xD0D3B1)
            rect(6, 16, 2, 7, (identityColor ?? style.shirt)); rect(6, 22, 2, 3, style.skin)
            rect(17, 16, 2, 7, (identityColor ?? style.shirt)); rect(17, 22, 2, 3, style.skin)
            rect(10, 13, 5, 3, style.skin)
            rect(7, 5, 11, 9, style.hair)
            rect(8, 7, 10, 7, style.skin)
            rect(7, 4, 10, 3, style.hair); rect(6, 6, 12, 3, style.hair)
            rect(7, 8, 2, 4, style.hair); rect(15, 6, 3, 3, style.hair)
            rect(11, 10, 1, 2, 0x302D38); rect(15, 10, 1, 2, 0x302D38)
            switch style.hairStyle {
            case 1: rect(9, 2, 2, 3, style.hair); rect(13, 2, 2, 3, style.hair)
            case 2: rect(6, 8, 2, 9, style.hair); rect(17, 8, 2, 8, style.hair)
            case 3: rect(10, 1, 5, 4, style.hair)
            case 4: rect(5, 4, 14, 5, style.hair); rect(6, 8, 2, 5, style.hair); rect(17, 8, 2, 5, style.hair)
            default: break
            }
            switch style.accessory {
            case 1: rect(9, 9, 8, 1, 0x394552); rect(10, 10, 3, 2, 0x48535A); rect(14, 10, 3, 2, 0x48535A)
            case 2: rect(6, 8, 2, 5, 0x374B57); rect(17, 8, 2, 5, 0x374B57)
            case 3: rect(11, 15, 2, 7, 0xA83E3E)
            case 4: rect(6, 11, 1, 2, 0xE8C15A); rect(18, 11, 1, 2, 0xE8C15A); rect(10, 3, 5, 2, 0xE57C7C)
            default: break
            }
        }
    }
}
