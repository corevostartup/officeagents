import Foundation

/// Falas locais da simulação visual (usadas quando o modelo ativo é o simulado).
protocol AgentBrain {
    func line(for agent: Agent) -> String
}

struct SimulatedAgentBrain: AgentBrain {
    func line(for agent: Agent) -> String {
        agent.role.lines.randomElement() ?? ""
    }
}

/// Cofre próprio do app para chaves de API (modelos e APIs externas).
/// Fica em ~/Library/Application Support/OfficeAgents/keys.json, só do
/// usuário (pasta 0700, arquivo 0600), conteúdo ofuscado — sem diálogo
/// de senha do macOS. As chaves são coladas pelo usuário ("Colar chaves
/// no cofre", com botão Pegar chave por provedor); o Keychain antigo
/// não é lido, porque trazer item a item pedia a senha em cada chave.
enum KeychainStore {

    private static var vaultURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory,
                                            in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser
        return base.appendingPathComponent("OfficeAgents", isDirectory: true)
            .appendingPathComponent("keys.json")
    }

    private static func xor(_ data: Data, id: UUID) -> Data {
        let seed = Array("OfficeAgents|\(NSUserName())|\(id.uuidString)".utf8)
        return Data(data.enumerated().map { index, byte in
            byte ^ seed[index % seed.count] ^ UInt8((index &* 31) & 0xFF)
        })
    }

    private static func readVault() -> [String: String] {
        guard let data = try? Data(contentsOf: vaultURL),
              let dict = try? JSONDecoder().decode([String: String].self, from: data)
        else { return [:] }
        return dict
    }

    private static func writeVault(_ dict: [String: String]) {
        let url = vaultURL
        let folder = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        guard let data = try? JSONEncoder().encode(dict) else { return }
        try? data.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes(
            [.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    static func save(_ key: String, for modelID: UUID) {
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        var dict = readVault()
        if key.isEmpty {
            dict.removeValue(forKey: modelID.uuidString)
        } else if let data = key.data(using: .utf8) {
            dict[modelID.uuidString] = xor(data, id: modelID).base64EncodedString()
        }
        writeVault(dict)
    }

    /// Leitura normal: só o cofre do app, nunca o Keychain (sem senha).
    static func load(for modelID: UUID) -> String? {
        guard let encoded = readVault()[modelID.uuidString],
              let data = Data(base64Encoded: encoded),
              let key = String(data: xor(data, id: modelID), encoding: .utf8)
        else { return nil }
        let clean = key.trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? nil : clean
    }

    /// Há chave aproveitável no cofre para este cadastro? (só sim/não,
    /// nunca expõe o valor). Entrada vazia/curta demais não conta.
    static func hasUsableKey(for modelID: UUID) -> Bool {
        guard let key = load(for: modelID) else { return false }
        return key.count >= 8 && !key.contains(where: { $0.isWhitespace })
    }

    static func delete(for modelID: UUID) {
        var dict = readVault()
        dict.removeValue(forKey: modelID.uuidString)
        writeVault(dict)
    }

}

enum ModelClientError: LocalizedError, Equatable {
    case badEndpoint(String)
    case http(Int, String)
    case emptyResponse
    case missingKey
    case unsupported(String)
    case contentFiltered
    /// Cota/créditos esgotados (402, 429 de cota, limite diário de
    /// modelo gratuito): provedor no ar, só sem cota. Não interna:
    /// o agente descansa e testa o retorno de tempos em tempos.
    case quota(detail: String, retryAfterSeconds: Double?)
    var isQuotaExhausted: Bool {
        if case .quota = self { return true }
        return false
    }
    var quotaRetryAfterSeconds: Double? {
        if case .quota(_, let retry) = self { return retry }
        return nil
    }
    /// Falha de chave (ausente ou recusada): reconectar não resolve;
    /// espera colar a chave no cofre ou recadastrar a chave.
    var isAuthFailure: Bool {
        switch self {
        case .missingKey: return true
        case .http(let code, _): return code == 401 || code == 403
        default: return false
        }
    }
    /// Falha permanente de cadastro/endpoint (404, não suportado,
    /// endpoint inválido): reconectar em loop não resolve e a
    /// notificação não deve repetir; espera correção do cadastro/app.
    var blocksReconnect: Bool {
        switch self {
        case .missingKey, .unsupported, .badEndpoint: return true
        case .http(let code, _): return code == 401 || code == 403 || code == 404 || code == 410
        default: return false
        }
    }
    var isEndpointFailure: Bool {
        if case .http(let code, _) = self { return code == 404 }
        return false
    }
    var errorDescription: String? {
        switch self {
        case .badEndpoint(let value): return "Endpoint inválido: \(value)"
        case .missingKey: return "Sem chave no cofre para este modelo. Cole a chave em «Colar chaves no cofre» ou recadastre a chave."
        case .http(let code, let body):
            if code == 410 || code == 404 {
                // Corpo enriquecido na chamada com modelo e substituto.
                if body.hasPrefix("MODELO_INDISPONIVEL|") {
                    return String(body.dropFirst("MODELO_INDISPONIVEL|".count))
                }
                return code == 410
                    ? "Este modelo foi descontinuado pelo provedor (HTTP 410) e não responde mais. Troque por um atual na tela de Modelos."
                    : "Este modelo não existe mais no provedor ou sua conta não tem acesso a ele (HTTP 404). Troque por um atual na tela de Modelos."
            }
            return code == 401 || code == 403 ? "Chave recusada pelo provedor (HTTP \(code)). Cole a chave em «Colar chaves no cofre» ou recadastre a chave." : "O provedor respondeu HTTP \(code). \(body.prefix(160))"
        case .emptyResponse: return "O modelo respondeu vazio."
        case .unsupported(let message): return message
        case .contentFiltered: return "A NVIDIA filtrou o conteúdo da imagem (CONTENT_FILTERED). Tente outro prompt."
        case .quota(let detail, _):
            return "Cota/créditos do modelo esgotados por agora (o provedor está no ar). O agente vai tentar outro modelo cadastrado; se nenhum responder, descansa e testa o retorno sozinho. \(String(detail.prefix(140)))"
        }
    }
}

/// Resultado da verificação autenticada de um modelo (sem gastar tokens).
enum ModelVerification: Equatable {
    case ok
    case missingKey
    case authFailed(Int)
    case unreachable
    case unknown(Int)
    /// Cota esgotada confirmada sem gastar tokens (ex.: OpenRouter
    /// /auth/key com limite atingido, ou 402/429 de cota).
    case quota(retryAfterSeconds: Double?)
    /// Não dá para verificar sem gastar uma geração (imagem NVIDIA):
    /// não interna nem declara "voltou" por isso.
    case notVerifiable
    var isAuthFailure: Bool {
        switch self {
        case .missingKey, .authFailed: return true
        default: return false
        }
    }
    var isQuota: Bool {
        if case .quota = self { return true }
        return false
    }
}

/// Chama o modelo ativo de um agente. O modelo é passivo: ele só responde
/// quando o orquestrador chama (rotina vencida, execução manual ou mensagem).
enum ModelClient {
    /// images: referências de imagem autorizadas pelo usuário, para
    /// modelos com visão (OpenAI/compatíveis, Anthropic, Gemini e
    /// Ollama com modelo de visão). Modelo sem visão devolve o erro
    /// do provedor, sem inventar que viu a imagem.
    static func complete(agent: Agent, model: AgentModelConfig,
                         system: String, prompt: String,
                         images: [(data: Data, mimeType: String)] = [],
                         maxTokens: Int? = nil) async throws -> String {
        // Sem chave no cofre a chamada sairia sem autenticação (401/403
        // na certa): falha antes, com mensagem acionável, sem gastar chamada.
        if model.provider.needsAPIKey && !KeychainStore.hasUsableKey(for: model.id) {
            throw ModelClientError.missingKey
        }
        do {
        switch model.provider {
        case .simulated:
            let line = SimulatedAgentBrain().line(for: agent)
            return "\(line) (rotina simulada, sem chamada de IA)"
        case .ollama:
            return try await ollamaChat(model: model, system: system, prompt: prompt, images: images, maxTokens: maxTokens)
        case .anthropic:
            return try await anthropicChat(model: model, system: system, prompt: prompt, images: images, maxTokens: maxTokens)
        case .gemini:
            return try await geminiChat(model: model, system: system, prompt: prompt, images: images, maxTokens: maxTokens)
        case .openAI, .openRouter, .groq, .nvidiaNIM, .deepSeek, .cerebras, .mistral, .kimi, .zai, .miniMax, .alibabaQwen, .openAICompatible:
            return try await openAIChat(model: model, system: system, prompt: prompt, images: images, maxTokens: maxTokens)
        case .pollinations, .cloudflareWorkersAI:
            throw ModelClientError.unsupported(
                "O provedor \(model.provider.rawValue) só gera imagem nesta integração e não conversa. Para tarefa de texto, ative um modelo de texto neste agente; para imagem, peça a imagem que ele gera e salva no Drive.")
        }
        } catch let error as ModelClientError {
            throw Self.enriched(error, model: model)
        }
    }

    /// 404/410 viram mensagem clara, com substituto atual quando há.
    static func enriched(_ error: ModelClientError, model: AgentModelConfig) -> ModelClientError {
        guard case .http(let code, _) = error, code == 404 || code == 410 else { return error }
        let replacement = CatalogModel.replacement(provider: model.provider, modelID: model.modelID)
        var message = code == 410
            ? "O modelo \(model.modelID) foi descontinuado pelo provedor (HTTP 410) e não responde mais."
            : "O modelo \(model.modelID) não existe mais no provedor ou sua conta não tem acesso a ele (HTTP 404)."
        if let replacement {
            message += " Substituto atual: \(replacement) — troque nas configurações do agente ou pela tela de Modelos."
        } else {
            message += " Escolha um modelo atual na tela de Modelos."
        }
        return .http(code, "MODELO_INDISPONIVEL|" + message)
    }

    /// Catálogo real do provedor, com a chave do cofre quando houver.
    /// OpenRouter: /models é público. Gemini/Anthropic têm formato
    /// próprio. Ollama: modelos instalados. NVIDIA: o catálogo lista
    /// IDs antigos sem endpoint gratuito, então presença aqui é só
    /// indício — quem prova é o teste mínimo no cartão.
    static func catalogIDs(provider: ModelProvider, apiKey: String) async throws -> Set<String> {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        switch provider {
        case .ollama:
            return Set(try await ollamaModels(endpoint: provider.defaultEndpoint))
        case .anthropic:
            var request = URLRequest(url: URL(string: provider.defaultEndpoint + "/v1/models")!)
            request.timeoutInterval = 15
            request.setValue(key, forHTTPHeaderField: "x-api-key")
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            let (data, response) = try await URLSession.shared.data(for: request)
            try check(response, data: data)
            struct Catalog: Decodable { struct Entry: Decodable { let id: String }; let data: [Entry] }
            return Set(try JSONDecoder().decode(Catalog.self, from: data).data.map(\.id))
        case .gemini:
            var request = URLRequest(url: URL(string: provider.defaultEndpoint + "/v1beta/models?pageSize=200")!)
            request.timeoutInterval = 15
            if !key.isEmpty { request.setValue(key, forHTTPHeaderField: "x-goog-api-key") }
            let (data, response) = try await URLSession.shared.data(for: request)
            try check(response, data: data)
            struct Catalog: Decodable { struct Entry: Decodable { let name: String }; let models: [Entry]? }
            let names = try JSONDecoder().decode(Catalog.self, from: data).models ?? []
            return Set(names.map { $0.name.replacingOccurrences(of: "models/", with: "") })
        case .openAI, .openRouter, .groq, .nvidiaNIM, .deepSeek, .cerebras, .mistral, .kimi, .zai, .miniMax, .alibabaQwen, .openAICompatible:
            return Set(try await catalogModels(endpoint: provider.defaultEndpoint, apiKey: key))
        case .pollinations:
            // Catálogo público, sem chave: ["sana"] no tier anônimo.
            var request = URLRequest(url: URL(string: provider.defaultEndpoint + "/models")!)
            request.timeoutInterval = 15
            let (data, response) = try await URLSession.shared.data(for: request)
            try check(response, data: data)
            if let names = try? JSONDecoder().decode([String].self, from: data) {
                return Set(names)
            }
            struct Catalog: Decodable {
                struct Entry: Decodable { let name: String?; let id: String? }
                let data: [Entry]?
            }
            let entries = (try? JSONDecoder().decode(Catalog.self, from: data))?.data ?? []
            return Set(entries.compactMap { $0.name ?? $0.id })
        case .cloudflareWorkersAI:
            // Sem Account ID não há catálogo para conferir: fica
            // "não conferido", nunca recomendado como garantido.
            throw ModelClientError.unsupported(
                "Cloudflare Workers AI: catálogo só com Account ID e token; geração não testada sem gastar cota.")
        case .simulated:
            return ["simulado"]
        }
    }

    /// Gera uma imagem com o modelo de imagem do agente e devolve os
    /// bytes (PNG/JPEG). A chave vem do cofre e nunca vai ao LLM.
    /// OpenAI e compatíveis: POST /images/generations. Gemini:
    /// generateContent com modalidade de imagem; Imagen: :predict.
    static func generateImage(model: AgentModelConfig, prompt: String, test: Bool = false) async throws -> Data {
        if model.provider.needsAPIKey && !KeychainStore.hasUsableKey(for: model.id) {
            throw ModelClientError.missingKey
        }
        switch model.provider {
        case .nvidiaNIM:
            // Imagem na NVIDIA não é compatível com OpenAI: o modelo
            // vai no caminho de ai.api.nvidia.com/v1/genai/<modelo>,
            // corpo {prompt,width,height,steps} e resposta
            // artifacts[].base64 (referência oficial do modelo).
            let modelPath = model.modelID
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            guard !modelPath.isEmpty,
                  let url = URL(string: "https://ai.api.nvidia.com/v1/genai/\(modelPath)") else {
                throw ModelClientError.badEndpoint(model.modelID)
            }
            // Parâmetros por família (referência oficial de cada
            // modelo): parâmetro fora da faixa derruba a chamada
            // com 422 — era o erro de schnell/flux.2-klein, que
            // aceitam no máximo 4 steps, e do SD 3.5, que usa
            // aspect_ratio em vez de width/height.
            let lower = modelPath.lowercased()
            // FLUX.1 dev/schnell/kontext foram descontinuados pela
            // NVIDIA em 06/12/2026 (HTTP 410 Gone): avisa claro,
            // sem gastar chamada nem mostrar JSON cru.
            if lower.contains("flux.1-dev") || lower.contains("flux.1-schnell")
                || lower.contains("flux.1-kontext") {
                throw ModelClientError.unsupported(
                    "O modelo \(model.modelID) foi descontinuado pela NVIDIA em 06/12/2026 e não gera mais imagem. Substituto atual: black-forest-labs/flux.2-klein-4b.")
            }
            if lower.contains("kontext") || lower.contains("image-edit") {
                throw ModelClientError.unsupported(
                    "O modelo \(model.modelID) é de EDIÇÃO de imagem: ele não gera do zero, precisa de uma imagem de entrada para editar. Para gerar do zero, use black-forest-labs/flux.2-klein-4b.")
            }
            var body: [String: Any] = ["prompt": String(prompt.prefix(2000))]
            if lower.contains("flux.2-klein") {
                // Referência oficial NVIDIA do flux.2-klein-4b:
                // cfg_scale no máximo 1, steps 1–4, sem campo mode
                // "base" (era o 422: cfg_scale 0 + mode inválido).
                body["cfg_scale"] = 1
                body["width"] = 1024; body["height"] = 1024
                body["steps"] = test ? 1 : 4
            } else if lower.contains("schnell") {
                body["mode"] = "base"; body["cfg_scale"] = 0
                body["width"] = 1024; body["height"] = 1024
                body["seed"] = 0; body["steps"] = test ? 1 : 4
            } else if lower.contains("stable-diffusion-3") {
                body["aspect_ratio"] = "1:1"; body["cfg_scale"] = 4.5
                body["steps"] = test ? 5 : 40; body["seed"] = 0
            } else if lower.contains("flux-3") {
                body["width"] = 1024; body["height"] = 1024
                body["cfg_scale"] = 3.5; body["steps"] = test ? 5 : 50
            } else if lower.contains("flux.1-dev") {
                body["mode"] = "base"; body["cfg_scale"] = 3.5
                body["width"] = 1024; body["height"] = 1024
                body["seed"] = 0; body["steps"] = test ? 5 : 50
            } else if lower.contains("qwen-image") {
                body["width"] = 1024; body["height"] = 1024
                body["steps"] = test ? 5 : 50
            } else {
                body["width"] = 1024; body["height"] = 1024
            }
            let data: Data
            do {
                data = try await postJSON(url: url, body: body,
                                          apiKey: KeychainStore.load(for: model.id),
                                          headers: ["Accept": "application/json"])
            } catch let error as ModelClientError {
                if case .http(let code, let detail) = error, code == 400 || code == 422 {
                    throw ModelClientError.unsupported(
                        "A NVIDIA recusou os parâmetros para o modelo \(model.modelID) (HTTP \(code)). Detalhe do provedor: \(String(detail.prefix(220)))")
                }
                if case .http(let code, _) = error, code == 410 {
                    throw ModelClientError.unsupported(
                        "O modelo \(model.modelID) foi descontinuado pela NVIDIA (HTTP 410) e não responde mais. Substituto atual: black-forest-labs/flux.2-klein-4b.")
                }
                if case .http(let code, _) = error, code == 429 {
                    throw ModelClientError.unsupported(
                        "A NVIDIA limitou as chamadas agora (HTTP 429) para o modelo \(model.modelID). Espere um pouco e tente de novo; o modelo não saiu do ar.")
                }
                if error.isEndpointFailure {
                    throw ModelClientError.unsupported(
                        "A NVIDIA respondeu 404 para o modelo de imagem \(model.modelID): ele não está disponível no caminho de geração da NVIDIA. Substituto atual: black-forest-labs/flux.2-klein-4b.")
                }
                throw error
            }
            struct Reply: Decodable {
                struct Artifact: Decodable { let base64: String?; let finishReason: String? }
                let artifacts: [Artifact]?
            }
            guard let artifact = try JSONDecoder().decode(Reply.self, from: data).artifacts?.first else {
                throw ModelClientError.emptyResponse
            }
            // Filtro antes do base64: artefato filtrado pode vir
            // sem imagem, e o diagnóstico é o bloqueio da conta.
            if let reason = artifact.finishReason, reason != "SUCCESS" {
                if reason == "CONTENT_FILTERED" {
                    throw ModelClientError.contentFiltered
                }
                throw ModelClientError.unsupported(
                    "A NVIDIA não concluiu a imagem (\(reason)). Tente outro prompt.")
            }
            guard let encoded = artifact.base64,
                  let bytes = Data(base64Encoded: encoded),
                  isImageBytes(bytes) else {
                throw ModelClientError.emptyResponse
            }
            return bytes
        case .openAI, .openRouter, .groq, .openAICompatible:
            var base = normalizedBase(model.endpoint, fallback: model.provider.defaultEndpoint)
            for suffix in ["/images/generations", "/chat/completions", "/models"] {
                if base.hasSuffix(suffix) { base = String(base.dropLast(suffix.count)) }
            }
            guard let url = URL(string: base + "/images/generations") else {
                throw ModelClientError.badEndpoint(model.endpoint)
            }
            let body: [String: Any] = [
                "model": model.modelID,
                "prompt": prompt,
                "n": 1,
                "size": "1024x1024",
                "response_format": "b64_json"
            ]
            let data = try await postJSON(url: url, body: body,
                                          apiKey: KeychainStore.load(for: model.id))
            struct Reply: Decodable {
                struct Entry: Decodable { let b64_json: String?; let url: String? }
                let data: [Entry]
            }
            guard let entry = try JSONDecoder().decode(Reply.self, from: data).data.first else {
                throw ModelClientError.emptyResponse
            }
            if let encoded = entry.b64_json, let bytes = Data(base64Encoded: encoded),
               isImageBytes(bytes) {
                return bytes
            }
            if let link = entry.url, let imageURL = URL(string: link) {
                let (bytes, response) = try await URLSession.shared.data(from: imageURL)
                try check(response, data: bytes)
                guard isImageBytes(bytes) else {
                    throw ModelClientError.emptyResponse
                }
                return bytes
            }
            throw ModelClientError.emptyResponse
        case .gemini:
            let base = normalizedBase(model.endpoint, fallback: ModelProvider.gemini.defaultEndpoint)
            let modelPath = model.modelID.hasPrefix("models/") ? model.modelID : "models/\(model.modelID)"
            var headers: [String: String] = [:]
            if let key = KeychainStore.load(for: model.id), !key.isEmpty {
                headers["x-goog-api-key"] = key
            }
            if model.modelID.lowercased().contains("imagen") {
                guard let url = URL(string: "\(base)/v1beta/\(modelPath):predict") else {
                    throw ModelClientError.badEndpoint(model.endpoint)
                }
                let body: [String: Any] = [
                    "instances": [["prompt": prompt]],
                    "parameters": ["sampleCount": 1]
                ]
                let data = try await postJSON(url: url, body: body, headers: headers)
                struct Reply: Decodable {
                    struct Prediction: Decodable { let bytesBase64Encoded: String? }
                    let predictions: [Prediction]?
                }
                guard let encoded = try JSONDecoder().decode(Reply.self, from: data)
                    .predictions?.first?.bytesBase64Encoded,
                      let bytes = Data(base64Encoded: encoded),
                      isImageBytes(bytes) else {
                    throw ModelClientError.emptyResponse
                }
                return bytes
            }
            guard let url = URL(string: "\(base)/v1beta/\(modelPath):generateContent") else {
                throw ModelClientError.badEndpoint(model.endpoint)
            }
            let body: [String: Any] = [
                "contents": [["role": "user", "parts":
                [["text": prompt]] as [[String: Any]]]],
                "generationConfig": ["responseModalities": ["IMAGE"]]
            ]
            let data = try await postJSON(url: url, body: body, headers: headers)
            struct Reply: Decodable {
                struct Candidate: Decodable {
                    struct Content: Decodable {
                        struct Part: Decodable {
                            struct InlineData: Decodable { let data: String? }
                            let inlineData: InlineData?
                        }
                        let parts: [Part]?
                    }
                    let content: Content?
                }
                let candidates: [Candidate]?
            }
            let parts = try JSONDecoder().decode(Reply.self, from: data)
                .candidates?.first?.content?.parts ?? []
            for part in parts {
                if let encoded = part.inlineData?.data,
                   let bytes = Data(base64Encoded: encoded),
                   isImageBytes(bytes) {
                    return bytes
                }
            }
            throw ModelClientError.emptyResponse
        case .pollinations:
            // Pollinations Classic: GET /prompt/<prompt> devolve os
            // bytes da imagem, sem conta nem chave. Tier anônimo:
            // modelo sana, 768×768, logo pequeno no canto e ritmo
            // lento (cerca de 1 imagem a cada 45 s por IP).
            var base = normalizedBase(model.endpoint,
                                      fallback: ModelProvider.pollinations.defaultEndpoint)
            if let range = base.range(of: "/prompt") {
                base = String(base[..<range.lowerBound])
            }
            let cleanPrompt = String(prompt
                .trimmingCharacters(in: .whitespacesAndNewlines).prefix(1500))
            guard !cleanPrompt.isEmpty else { throw ModelClientError.emptyResponse }
            var components = URLComponents(string: base)
            let encodedPrompt = cleanPrompt.addingPercentEncoding(
                withAllowedCharacters: CharacterSet.urlPathAllowed
                    .subtracting(CharacterSet(charactersIn: "/?#"))) ?? cleanPrompt
            components?.percentEncodedPath = "/prompt/" + encodedPrompt
            let modelID = model.modelID.trimmingCharacters(in: .whitespacesAndNewlines)
            components?.queryItems = [
                URLQueryItem(name: "model", value: modelID.isEmpty ? "sana" : modelID),
                URLQueryItem(name: "width", value: "768"),
                URLQueryItem(name: "height", value: "768"),
                URLQueryItem(name: "seed", value: String(Int.random(in: 1...999_999))),
                URLQueryItem(name: "nologo", value: "true"),
                URLQueryItem(name: "private", value: "true")
            ]
            guard let url = components?.url else {
                throw ModelClientError.badEndpoint(model.endpoint)
            }
            var request = URLRequest(url: url)
            request.timeoutInterval = 180
            request.setValue("image/jpeg,image/png,image/webp",
                             forHTTPHeaderField: "Accept")
            let (bytes, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse,
               http.statusCode == 429 {
                throw ModelClientError.unsupported(
                    "A Pollinations limitou o ritmo do tier grátis sem chave (HTTP 429): cerca de 1 imagem a cada 45 segundos. Espere um pouco e repita a tarefa; o modelo não saiu do ar.")
            }
            try check(response, data: bytes)
            guard isImageBytes(bytes) else {
                let detail = String(data: bytes, encoding: .utf8) ?? ""
                throw ModelClientError.unsupported(
                    "A Pollinations respondeu sem imagem válida. Detalhe: \(String(detail.prefix(220)))")
            }
            return bytes
        case .cloudflareWorkersAI:
            // Workers AI: POST /accounts/<Account ID>/ai/run/<modelo>
            // com Bearer token; resposta JSON com result.image em
            // base64 (JPEG). O Account ID vai no endpoint cadastrado.
            let endpoint = model.endpoint
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if endpoint.isEmpty || endpoint.contains("SEU_ACCOUNT_ID")
                || endpoint.contains("{account") {
                throw ModelClientError.unsupported(
                    "Falta o Account ID da Cloudflare neste cadastro: adicione o modelo pela tela de Modelos informando Account ID e token, ou edite o Endpoint nas configurações do agente trocando SEU_ACCOUNT_ID pelo seu Account ID.")
            }
            var base = normalizedBase(endpoint,
                                      fallback: ModelProvider.cloudflareWorkersAI.defaultEndpoint)
            // Aceita só o Account ID, a base da conta ou a URL /ai/run.
            if !base.contains("://") {
                base = "https://api.cloudflare.com/client/v4/accounts/\(base)/ai/run"
            } else if base.hasSuffix("/client/v4") {
                throw ModelClientError.unsupported(
                    "Falta o Account ID da Cloudflare neste cadastro: o Endpoint precisa conter /accounts/<Account ID>/ai/run.")
            } else if !base.contains("/ai/run") {
                base += "/ai/run"
            }
            let modelPath = model.modelID
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            guard !modelPath.isEmpty,
                  let url = URL(string: base + "/" + modelPath) else {
                throw ModelClientError.badEndpoint(model.endpoint)
            }
            let body: [String: Any] = [
                "prompt": String(prompt.prefix(2048)),
                "steps": 4
            ]
            let data = try await postJSON(
                url: url, body: body,
                apiKey: KeychainStore.load(for: model.id))
            struct Reply: Decodable {
                struct Result: Decodable { let image: String? }
                struct Failure: Decodable { let message: String? }
                let success: Bool?
                let result: Result?
                let errors: [Failure]?
            }
            let reply = try JSONDecoder().decode(Reply.self, from: data)
            guard reply.success != false,
                  let encoded = reply.result?.image,
                  let bytes = Data(base64Encoded: encoded),
                  isImageBytes(bytes) else {
                let detail = reply.errors?.compactMap(\.message)
                    .joined(separator: "; ") ?? ""
                throw ModelClientError.unsupported(
                    "A Cloudflare Workers AI não devolveu imagem válida. \(String(detail.prefix(220)))")
            }
            return bytes
        case .anthropic, .ollama, .simulated, .deepSeek, .cerebras, .mistral, .kimi, .zai, .miniMax, .alibabaQwen:
            throw ModelClientError.unsupported(
                "O provedor \(model.provider.rawValue) não gera imagem por esta integração. Use Pollinations (grátis, sem chave), Cloudflare Workers AI, OpenAI, Gemini, NVIDIA NIM ou API compatível com OpenAI.")
        }
    }

    /// Lista os modelos instalados no Ollama local, para preencher a configuração.
    static func ollamaModels(endpoint: String) async throws -> [String] {
        let base = normalizedBase(endpoint, fallback: ModelProvider.ollama.defaultEndpoint)
        guard let url = URL(string: base + "/api/tags") else {
            throw ModelClientError.badEndpoint(endpoint)
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        let (data, response) = try await URLSession.shared.data(for: request)
        try check(response, data: data)
        struct Tags: Decodable { struct Entry: Decodable { let name: String }; let models: [Entry] }
        return try JSONDecoder().decode(Tags.self, from: data).models.map(\.name).sorted()
    }

    /// Lista os modelos do catálogo de uma API compatível com OpenAI
    /// (ex.: NVIDIA NIM em /v1/models), usando a chave digitada na configuração.
    static func catalogModels(endpoint: String, apiKey: String) async throws -> [String] {
        var base = normalizedBase(endpoint, fallback: ModelProvider.nvidiaNIM.defaultEndpoint)
        if base.hasSuffix("/models") { base = String(base.dropLast("/models".count)) }
        guard let url = URL(string: base + "/models") else {
            throw ModelClientError.badEndpoint(endpoint)
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !key.isEmpty {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        try check(response, data: data)
        struct Catalog: Decodable { struct Entry: Decodable { let id: String }; let data: [Entry] }
        return try JSONDecoder().decode(Catalog.self, from: data).data.map(\.id).sorted()
    }

    /// Verificação autenticada, sem gastar tokens: GET no endpoint de
    /// modelos COM a chave do cofre (antes era sem autenticação e um
    /// 401 contava como "no ar", dando alta falsa na Enfermaria).
    static func verify(model: AgentModelConfig) async -> ModelVerification {
        if model.provider == .simulated { return .ok }
        if model.provider.needsAPIKey && !KeychainStore.hasUsableKey(for: model.id) {
            return .missingKey
        }
        // Imagem NVIDIA: o catálogo de chat não prova nada e gerar
        // para testar gastaria cota. Não verificável sem geração:
        // não interna e não gera "modelo voltou" falso.
        if model.effectiveKind == .image {
            return .notVerifiable
        }
        let base: String
        let path: String
        var headers: [String: String] = [:]
        let key = KeychainStore.load(for: model.id) ?? ""
        switch model.provider {
        case .ollama:
            base = normalizedBase(model.endpoint, fallback: ModelProvider.ollama.defaultEndpoint)
            path = "/api/tags"
        case .anthropic:
            base = normalizedBase(model.endpoint, fallback: ModelProvider.anthropic.defaultEndpoint)
            path = "/v1/models"
            headers = ["x-api-key": key, "anthropic-version": "2023-06-01"]
        case .gemini:
            base = normalizedBase(model.endpoint, fallback: ModelProvider.gemini.defaultEndpoint)
            path = "/v1beta/models"
            headers = ["x-goog-api-key": key]
        case .openAI, .openRouter, .groq, .nvidiaNIM, .deepSeek, .cerebras, .mistral, .kimi, .zai, .miniMax, .alibabaQwen, .openAICompatible:
            var value = normalizedBase(model.endpoint, fallback: model.provider.defaultEndpoint)
            if value.hasSuffix("/models") { value = String(value.dropLast("/models".count)) }
            if value.hasSuffix("/chat/completions") { value = String(value.dropLast("/chat/completions".count)) }
            base = value
            // /models do OpenRouter é público; /auth/key valida a chave.
            path = model.provider == .openRouter ? "/auth/key" : "/models"
            headers = ["Authorization": "Bearer \(key)"]
        case .pollinations, .cloudflareWorkersAI:
            // Só imagem: a verificação leve já retornou acima.
            return .notVerifiable
        case .simulated:
            return .ok
        }
        guard let url = URL(string: base + path) else { return .unreachable }
        var request = URLRequest(url: url)
        request.timeoutInterval = 12
        for (field, value) in headers { request.setValue(value, forHTTPHeaderField: field) }
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else { return .unreachable }
            let body = String(data: data, encoding: .utf8) ?? ""
            if isQuotaResponse(status: http.statusCode, body: body, headers: http) {
                return .quota(retryAfterSeconds: retryAfterSeconds(from: http, body: body))
            }
            // OpenRouter /auth/key: limite atingido confirma cota
            // esgotada sem gastar token nenhum.
            if model.provider == .openRouter, (200..<300).contains(http.statusCode),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let info = json["data"] as? [String: Any] {
                let remaining = (info["limit_remaining"] as? NSNumber)?.doubleValue
                let limit = (info["limit"] as? NSNumber)?.doubleValue
                let usage = (info["usage"] as? NSNumber)?.doubleValue
                if let remaining, remaining <= 0 { return .quota(retryAfterSeconds: nil) }
                if let limit, let usage, limit > 0, usage >= limit {
                    return .quota(retryAfterSeconds: nil)
                }
            }
            switch http.statusCode {
            case 200..<300: return .ok
            case 401, 403: return .authFailed(http.statusCode)
            case 404, 405: return .unknown(http.statusCode)
            default: return http.statusCode >= 500 ? .unreachable : .unknown(http.statusCode)
            }
        } catch {
            return .unreachable
        }
    }

    /// Compatibilidade: no ar só com verificação autenticada ok.
    static func isReachable(model: AgentModelConfig) async -> Bool? {
        switch await verify(model: model) {
        case .ok, .notVerifiable: return true
        case .unknown: return model.provider == .openAICompatible
        case .missingKey, .authFailed, .unreachable, .quota: return false
        }
    }

    /// Teste mínimo de retorno de cota: primeiro a verificação
    /// autenticada sem tokens (OpenRouter confirma cota pelo
    /// /auth/key); se ela não prova a cota, uma chamada bem básica,
    /// a menor possível ("oi", 1 token de saída), só para saber se
    /// já voltou. Retorna true = voltou; lança .quota = continua
    /// sem cota. Imagem: não gera imagem para testar — liberado
    /// após a espera, a próxima tarefa confirma.
    static func probeQuotaReturn(agent: Agent, model: AgentModelConfig) async throws -> Bool {
        switch await verify(model: model) {
        case .quota(let retry):
            throw ModelClientError.quota(detail: "cota ainda esgotada", retryAfterSeconds: retry)
        case .missingKey:
            throw ModelClientError.missingKey
        case .notVerifiable:
            return true
        case .ok, .unknown, .unreachable, .authFailed:
            // A verificação do catálogo NÃO barra o teste: há
            // provedor que recusa o GET de modelos (403) com o
            // chat funcionando. Quem prova é a chamada mínima;
            // chave recusada de verdade aparece nela também.
            break
        }
        do {
            // 16 tokens, não 1: modelo de raciocínio gasta o
            // primeiro token pensando e devolve conteúdo nulo,
            // o que marcava agente online como offline.
            _ = try await complete(agent: agent, model: model,
                                   system: "Responda só: ok", prompt: "oi",
                                   maxTokens: 16)
            return true
        } catch ModelClientError.emptyResponse {
            // Provedor respondeu (só cortou no limite do teste).
            return true
        } catch is DecodingError {
            // HTTP 200 com formato inesperado (ex.: content nulo
            // de modelo de raciocínio): o provedor respondeu.
            return true
        }
    }

    /// Prova real e mínima de que o modelo funciona agora, sem
    /// gastar token à toa: OpenRouter confirma cota pelo
    /// /auth/key sem chamada de chat; os demais recebem uma
    /// chamada curtíssima ("oi", teto de 16 tokens de saída).
    /// Imagem e simulado não são prováveis sem gerar: retorna
    /// false (não provado), sem lançar.
    static func probeWorking(agent: Agent, model: AgentModelConfig) async throws -> Bool {
        if model.provider == .simulated || model.effectiveKind == .image {
            return false
        }
        if model.provider == .openRouter {
            switch await verify(model: model) {
            case .ok:
                return true
            case .quota(let retry):
                throw ModelClientError.quota(detail: "cota esgotada confirmada na verificação",
                                             retryAfterSeconds: retry)
            case .missingKey:
                throw ModelClientError.missingKey
            case .authFailed(let code):
                throw ModelClientError.http(code, "chave recusada")
            case .unknown, .unreachable, .notVerifiable:
                break
            }
        }
        do {
            _ = try await complete(agent: agent, model: model,
                                   system: "Responda só: ok", prompt: "oi",
                                   maxTokens: 16)
            return true
        } catch ModelClientError.emptyResponse {
            return true
        } catch is DecodingError {
            return true
        }
    }

    /// Bytes são mesmo imagem (JPEG/PNG/WebP/GIF), e não JSON de
    /// erro disfarçado de sucesso — imagem salva no Drive tem que
    /// ser imagem de verdade.
    private static func isImageBytes(_ data: Data) -> Bool {
        let head = [UInt8](data.prefix(12))
        if head.starts(with: [0xFF, 0xD8, 0xFF]) { return true }
        if head.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return true }
        if head.starts(with: [0x47, 0x49, 0x46, 0x38]) { return true }
        if head.count >= 12,
           Array(head[0..<4]) == [0x52, 0x49, 0x46, 0x46],
           Array(head[8..<12]) == [0x57, 0x45, 0x42, 0x50] { return true }
        return false
    }

    private static func normalizedBase(_ endpoint: String, fallback: String) -> String {
        var value = endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty { value = fallback }
        while value.hasSuffix("/") { value.removeLast() }
        return value
    }

    /// É cota/créditos esgotados, e não queda? 402 sempre; 429 só
    /// quando o corpo fala de cota/crédito/limite diário/gratuito
    /// ou a espera informada é longa (reset de cota, não limite
    /// por minuto). 429 comum continua limite temporário.
    static func isQuotaResponse(status: Int, body: String, headers: HTTPURLResponse? = nil) -> Bool {
        if status == 402 { return true }
        let text = body.lowercased()
        let keywords = ["insufficient credit", "insufficient_quota", "insufficient quota",
                        "quota exceeded", "exceeded your current quota", "out of credits",
                        "no credits", "credit balance", "billing", "payment required",
                        "free-models-per-day", "per-day", "daily limit", "limite diário",
                        "limite diario", "cota esgotada", "sem créditos", "sem creditos",
                        "rate limit exceeded: free", "tokens per day", "requests per day",
                        "neurons", "daily free allocation", "workers ai free"]
        if keywords.contains(where: { text.contains($0) }) {
            return status == 429 || status == 403 || status == 400
        }
        if status == 429, let headers,
           let retry = retryAfterSeconds(from: headers, body: body), retry > 900 {
            return true
        }
        return false
    }

    /// Espera informada pelo provedor: Retry-After (segundos ou
    /// data), headers de reset e campos do corpo, quando houver.
    static func retryAfterSeconds(from http: HTTPURLResponse, body: String) -> Double? {
        func header(_ name: String) -> String? {
            http.value(forHTTPHeaderField: name)
        }
        if let value = header("Retry-After") {
            if let seconds = Double(value) { return max(0, seconds) }
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
            if let date = formatter.date(from: value) {
                return max(0, date.timeIntervalSinceNow)
            }
        }
        for name in ["x-ratelimit-reset", "ratelimit-reset",
                     "x-ratelimit-reset-requests", "x-ratelimit-reset-tokens"] {
            guard let value = header(name) else { continue }
            if let seconds = parseResetValue(value) { return seconds }
        }
        // Corpo JSON: retry_after / retryAfter em segundos.
        if let data = body.data(using: .utf8),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            func find(_ dict: [String: Any]) -> Double? {
                for key in ["retry_after", "retryAfter", "retry_after_seconds"] {
                    if let number = dict[key] as? NSNumber { return number.doubleValue }
                    if let text = dict[key] as? String, let number = Double(text) { return number }
                }
                for value in dict.values {
                    if let nested = value as? [String: Any], let found = find(nested) {
                        return found
                    }
                }
                return nil
            }
            if let seconds = find(json) { return max(0, seconds) }
        }
        return nil
    }

    /// Reset pode vir como timestamp, segundos ou duração ("6m0s").
    private static func parseResetValue(_ value: String) -> Double? {
        let clean = value.trimmingCharacters(in: .whitespaces)
        if let number = Double(clean) {
            // Timestamp Unix (segundos ou milissegundos).
            if number > 1_000_000_000_000 { return max(0, number / 1000 - Date().timeIntervalSince1970) }
            if number > 1_000_000_000 { return max(0, number - Date().timeIntervalSince1970) }
            return max(0, number)
        }
        var total = 0.0
        var matched = false
        let pattern = #"([0-9.]+)\s*(h|m|s|ms)"#
        if let regex = try? NSRegularExpression(pattern: pattern) {
            for match in regex.matches(in: clean, range: NSRange(clean.startIndex..., in: clean)) {
                guard let amountRange = Range(match.range(at: 1), in: clean),
                      let unitRange = Range(match.range(at: 2), in: clean),
                      let amount = Double(clean[amountRange]) else { continue }
                matched = true
                switch clean[unitRange] {
                case "h": total += amount * 3600
                case "m": total += amount * 60
                case "ms": total += amount / 1000
                default: total += amount
                }
            }
        }
        return matched ? total : nil
    }

    private static func check(_ response: URLResponse, data: Data) throws {
        guard let http = response as? HTTPURLResponse else { return }
        guard (200..<300).contains(http.statusCode) else {
            let body = String(data: data, encoding: .utf8) ?? ""
            if isQuotaResponse(status: http.statusCode, body: body, headers: http) {
                throw ModelClientError.quota(
                    detail: body,
                    retryAfterSeconds: retryAfterSeconds(from: http, body: body))
            }
            throw ModelClientError.http(http.statusCode, body)
        }
    }

    private static func postJSON(url: URL, body: [String: Any], apiKey: String? = nil,
                                 headers: [String: String] = [:]) async throws -> Data {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 180
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let cleanKey = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !cleanKey.isEmpty {
            request.setValue("Bearer \(cleanKey)", forHTTPHeaderField: "Authorization")
        }
        for (field, value) in headers {
            request.setValue(value, forHTTPHeaderField: field)
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: request)
        try check(response, data: data)
        return data
    }

    private static func ollamaChat(model: AgentModelConfig, system: String, prompt: String,
                                   images: [(data: Data, mimeType: String)] = [],
                                   maxTokens: Int? = nil) async throws -> String {
        var base = normalizedBase(model.endpoint, fallback: ModelProvider.ollama.defaultEndpoint)
        if base.hasSuffix("/api/chat") { base = String(base.dropLast("/api/chat".count)) }
        guard let url = URL(string: base + "/api/chat") else {
            throw ModelClientError.badEndpoint(model.endpoint)
        }
        var body: [String: Any] = [
            "model": model.modelID,
            "stream": false,
            "messages": [
                ["role": "system", "content": system],
                images.isEmpty
                    ? ["role": "user", "content": prompt]
                    : ["role": "user", "content": prompt,
                       "images": images.map { $0.data.base64EncodedString() }] as [String: Any]
            ]
        ]
        if let maxTokens { body["options"] = ["num_predict": maxTokens] }
        let data = try await postJSON(url: url, body: body)
        struct Reply: Decodable { struct Message: Decodable { let content: String }; let message: Message }
        let text = try JSONDecoder().decode(Reply.self, from: data).message.content
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw ModelClientError.emptyResponse }
        return text
    }

    private static func openAIChat(model: AgentModelConfig, system: String, prompt: String,
                                   images: [(data: Data, mimeType: String)] = [],
                                   maxTokens: Int? = nil) async throws -> String {
        var base = normalizedBase(model.endpoint, fallback: model.provider.defaultEndpoint)
        if base.hasSuffix("/chat/completions") { base = String(base.dropLast("/chat/completions".count)) }
        guard let url = URL(string: base + "/chat/completions") else {
            throw ModelClientError.badEndpoint(model.endpoint)
        }
        let userContent: Any = images.isEmpty ? prompt
            : ([["type": "text", "text": prompt]] as [[String: Any]])
                + images.map { image in
                    ["type": "image_url",
                     "image_url": ["url": "data:\(image.mimeType);base64,\(image.data.base64EncodedString())"]] as [String: Any]
                }
        var body: [String: Any] = [
            "model": model.modelID,
            "messages": [
                ["role": "system", "content": system],
                ["role": "user", "content": userContent]
            ]
        ]
        if let maxTokens { body["max_tokens"] = maxTokens }
        let data: Data
        do {
            data = try await postJSON(url: url, body: body, apiKey: KeychainStore.load(for: model.id))
        } catch let error as ModelClientError {
            // Modelo novo (OpenAI) recusa max_tokens e pede
            // max_completion_tokens: sem isso a chamada morria
            // com HTTP 400 mesmo com o modelo respondendo nas
            // tarefas (que não mandam limite).
            guard let maxTokens, case .http(let code, let detail) = error,
                  code == 400, detail.contains("max_tokens")
            else { throw error }
            body.removeValue(forKey: "max_tokens")
            body["max_completion_tokens"] = maxTokens
            data = try await postJSON(url: url, body: body, apiKey: KeychainStore.load(for: model.id))
        }
        struct Reply: Decodable {
            struct Choice: Decodable {
                struct Message: Decodable { let content: String? }
                let message: Message?
            }
            let choices: [Choice]?
        }
        // content nulo é comum em modelo de raciocínio que cortou
        // pensando: vira resposta vazia, não erro de decodificação.
        let text = (try JSONDecoder().decode(Reply.self, from: data)
            .choices?.first?.message?.content ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw ModelClientError.emptyResponse }
        return text
    }

    private static func anthropicChat(model: AgentModelConfig, system: String, prompt: String,
                                      images: [(data: Data, mimeType: String)] = [],
                                      maxTokens: Int? = nil) async throws -> String {
        var base = normalizedBase(model.endpoint, fallback: ModelProvider.anthropic.defaultEndpoint)
        if base.hasSuffix("/v1/messages") { base = String(base.dropLast("/v1/messages".count)) }
        guard let url = URL(string: base + "/v1/messages") else {
            throw ModelClientError.badEndpoint(model.endpoint)
        }
        let body: [String: Any] = [
            "model": model.modelID,
            "max_tokens": maxTokens ?? 1024,
            "system": system,
            "messages": [["role": "user", "content": images.isEmpty ? prompt as Any
                : (images.map { image in
                    ["type": "image",
                     "source": ["type": "base64", "media_type": image.mimeType,
                                "data": image.data.base64EncodedString()]] as [String: Any]
                  } + [["type": "text", "text": prompt] as [String: Any]])]]
        ]
        var headers = ["anthropic-version": "2023-06-01"]
        if let key = KeychainStore.load(for: model.id), !key.isEmpty {
            headers["x-api-key"] = key
        }
        let data = try await postJSON(url: url, body: body, headers: headers)
        struct Reply: Decodable {
            struct Block: Decodable { let type: String; let text: String? }
            let content: [Block]
        }
        let text = try JSONDecoder().decode(Reply.self, from: data).content
            .compactMap(\.text).joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw ModelClientError.emptyResponse }
        return text
    }

    private static func geminiChat(model: AgentModelConfig, system: String, prompt: String,
                                   images: [(data: Data, mimeType: String)] = [],
                                   maxTokens: Int? = nil) async throws -> String {
        let base = normalizedBase(model.endpoint, fallback: ModelProvider.gemini.defaultEndpoint)
        let modelPath = model.modelID.hasPrefix("models/") ? model.modelID : "models/\(model.modelID)"
        guard let url = URL(string: "\(base)/v1beta/\(modelPath):generateContent") else {
            throw ModelClientError.badEndpoint(model.endpoint)
        }
        var body: [String: Any] = [
            "systemInstruction": ["parts": [["text": system]]],
            "contents": [["role": "user", "parts": [["text": prompt]]]]
        ]
        if let maxTokens {
            body["generationConfig"] = ["maxOutputTokens": maxTokens]
        }
        var headers: [String: String] = [:]
        if let key = KeychainStore.load(for: model.id), !key.isEmpty {
            headers["x-goog-api-key"] = key
        }
        let data = try await postJSON(url: url, body: body, headers: headers)
        struct Reply: Decodable {
            struct Candidate: Decodable {
                struct Content: Decodable {
                    struct Part: Decodable { let text: String? }
                    let parts: [Part]?
                }
                let content: Content?
            }
            let candidates: [Candidate]?
        }
        let text = (try JSONDecoder().decode(Reply.self, from: data).candidates?.first?.content?.parts ?? [])
            .compactMap(\.text).joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw ModelClientError.emptyResponse }
        return text
    }
}
