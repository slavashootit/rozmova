import Foundation

/// A finished call report, whichever provider wrote it.
struct AIReport {
    let text: String
    /// The model that actually answered, as the server names it.
    let model: String
    let inputTokens: Int
    let outputTokens: Int
    /// The answer hit the length limit; the tail is missing.
    let truncated: Bool
}

/// Streaming `chat/completions`, the protocol xAI, OpenAI and many other servers share.
enum OpenAICompatible {
    struct Service {
        /// Shown in error messages.
        let name: String
        let baseURL: String
        /// nil for a server that needs no key.
        let key: String?
        let model: String
        /// Ask for token counts in the stream. Not every server accepts the option.
        let includeUsage: Bool
    }

    /// `https://host/v1` plus `/chat/completions`; a full endpoint is accepted as it is.
    static func endpoint(_ base: String) -> URL? {
        var string = base.trimmingCharacters(in: .whitespacesAndNewlines)
        while string.hasSuffix("/") { string.removeLast() }
        if !string.hasSuffix("/chat/completions") { string += "/chat/completions" }
        guard let url = URL(string: string), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https", url.host?.isEmpty == false else { return nil }
        return url
    }

    static func complete(_ service: Service, system: String, user: String) async throws -> AIReport {
        guard let url = endpoint(service.baseURL) else { throw AIError.badAddress(service.baseURL) }
        var body: [String: Any] = [
            "model": service.model,
            "stream": true,
            "messages": [["role": "system", "content": system], ["role": "user", "content": user]],
        ]
        if service.includeUsage { body["stream_options"] = ["include_usage": true] }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        // Idle time between streamed bytes; the model may think for a while before writing.
        request.timeoutInterval = 600
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let key = service.key, !key.isEmpty {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        do {
            for attempt in 1...4 {
                let (bytes, response) = try await URLSession.shared.bytes(for: request)
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                if status == 200 { return try await read(bytes, service: service) }
                var data = Data()
                for try await byte in bytes { data.append(byte) }
                let (message, code) = errorDetails(data, status: status)
                // Rate limit and server hiccups pass; an empty balance does not.
                if (status == 429 || status >= 500), code != "insufficient_quota", attempt < 4 {
                    let wait = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "retry-after")
                        .flatMap { Double($0) } ?? Double(attempt * 15)
                    Log.info("\(service.name) \(status), retrying in \(Int(wait)) s")
                    try await Task.sleep(nanoseconds: UInt64(max(0, min(wait, 120)) * 1_000_000_000))
                    continue
                }
                throw failure(status: status, message: message, code: code, service: service)
            }
        } catch let error as URLError {
            throw AIError.failed(service.name, error.localizedDescription)
        }
        throw AIError.failed(service.name, tr("сервіс перевантажений, спробуй пізніше", "the service is overloaded, try again later"))
    }

    /// Server-sent events: `choices[0].delta.content` pieces, then `data: [DONE]`.
    private static func read(_ bytes: URLSession.AsyncBytes, service: Service) async throws -> AIReport {
        var text = ""
        var refusal = ""
        var model = service.model
        var input = 0
        var output = 0
        var finish = ""
        var done = false
        for try await line in bytes.lines {
            guard line.hasPrefix("data:") else { continue }
            let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            if payload == "[DONE]" {
                done = true
                break
            }
            guard let json = try? JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any] else { continue }
            if let error = json["error"], !(error is NSNull) {
                throw AIError.failed(service.name, errorDetails(Data(payload.utf8), status: 200).message)
            }
            if let name = json["model"] as? String, !name.isEmpty { model = name }
            if let usage = json["usage"] as? [String: Any] {
                input = usage["prompt_tokens"] as? Int ?? input
                output = usage["completion_tokens"] as? Int ?? output
            }
            guard let choice = (json["choices"] as? [[String: Any]])?.first else { continue }
            let delta = choice["delta"] as? [String: Any]
            text += delta?["content"] as? String ?? ""
            refusal += delta?["refusal"] as? String ?? ""
            if let reason = choice["finish_reason"] as? String { finish = reason }
        }
        let report = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if report.isEmpty {
            if !refusal.isEmpty || finish == "content_filter" { throw AIError.refused(service.name) }
            throw AIError.failed(service.name, tr("порожня відповідь. Перевір модель і адресу сервера.",
                                                  "empty answer. Check the model and the server address."))
        }
        // A stream that ends with neither mark was cut off on the way.
        let truncated = finish == "length" || finish == "content_filter" || (!done && finish.isEmpty)
        return AIReport(text: report, model: model, inputTokens: input, outputTokens: output, truncated: truncated)
    }

    /// Servers disagree on the shape: `{"error":{"message","code"}}`, `{"error":"…"}`,
    /// `{"message":"…"}`, `{"detail":"…"}` or plain text.
    private static func errorDetails(_ data: Data, status: Int) -> (message: String, code: String) {
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let nested = json?["error"] as? [String: Any]
        let message = nested?["message"] as? String
            ?? json?["error"] as? String
            ?? json?["message"] as? String
            ?? json?["detail"] as? String
            ?? String(decoding: data.prefix(300), as: UTF8.self)
        let code = nested?["code"] as? String ?? json?["code"] as? String ?? ""
        return (message.isEmpty ? HTTPURLResponse.localizedString(forStatusCode: status) : message, code)
    }

    private static func failure(status: Int, message: String, code: String, service: Service) -> AIError {
        let lower = message.lowercased()
        if status == 401 || status == 403 || code == "invalid_api_key" || (status == 400 && lower.contains("api key")) {
            return .badKey(service.name, status, message)
        }
        let unknownModel = lower.contains("model")
            && (lower.contains("not found") || lower.contains("does not exist") || lower.contains("not exist"))
        if code == "model_not_found" || unknownModel {
            return .badModel(service.name, service.model, message)
        }
        if status == 404 { return .notFound(service.name, service.model, message) }
        return .http(service.name, status, message)
    }
}

enum AIError: LocalizedError {
    case noKey(String)
    case noSetup
    case badAddress(String)
    case badKey(String, Int, String)
    case badModel(String, String, String)
    case notFound(String, String, String)
    case http(String, Int, String)
    case refused(String)
    case failed(String, String)

    var errorDescription: String? {
        switch self {
        case .noKey(let name):
            return tr("Немає ключа \(name) (Налаштування → Розпізнавання).", "No \(name) API key (Settings → Speech).")
        case .noSetup:
            return tr("Вкажи адресу сервера й модель (Налаштування → Розпізнавання).",
                      "Set the server address and model (Settings → Speech).")
        case .badAddress(let address):
            return tr("Неправильна адреса сервера: «\(address)». Потрібна на кшталт https://host/v1.",
                      "Invalid server address: “\(address)”. It should look like https://host/v1.")
        case .badKey(let name, let status, let message):
            return tr("\(name): ключ не підходить або не має доступу (\(status)): \(message)",
                      "\(name): the API key was rejected or has no access (\(status)): \(message)")
        case .badModel(let name, let model, let message):
            return tr("\(name): немає моделі «\(model)» або вона недоступна: \(message)",
                      "\(name): model “\(model)” is unknown or unavailable: \(message)")
        case .notFound(let name, let model, let message):
            return tr("\(name) 404: перевір адресу сервера й назву моделі «\(model)»: \(message)",
                      "\(name) 404: check the server address and the model name “\(model)”: \(message)")
        case .http(let name, let status, let message):
            return "\(name) \(status): \(message)"
        case .refused(let name):
            return tr("\(name) відмовився аналізувати цей запис.", "\(name) declined to analyze this recording.")
        case .failed(let name, let message):
            return "\(name): \(message)"
        }
    }
}
