import Foundation
import FoundationModels
import JobellKit

/// Another model behind the same Foundation Models API, for measuring it against Apple's.
///
/// The model runs in a local server speaking the OpenAI chat format (`mlx_lm server` on this
/// Mac), so nothing leaves the machine. Set `JOBELL_MODEL_URL` to the server's base URL and
/// `JOBELL_MODEL_NAME` to the model it serves; the pipeline, prompts and validators are the ones
/// the app uses.
///
/// Guided generation is ours to provide here. The framework hands the executor the output
/// schema but does not constrain another model's decoding, so the schema goes into the system
/// message and the reply is taken as JSON. A reply that does not parse fails that stage, and the
/// harness counts it, because how often that happens is part of what is being measured.
@available(macOS 27.0, *)
struct LocalServerModel: LanguageModel {
    typealias Executor = LocalServerExecutor
    let configuration: LocalServerExecutor.Configuration

    var capabilities: LanguageModelCapabilities { LanguageModelCapabilities([.guidedGeneration]) }
    var executorConfiguration: LocalServerExecutor.Configuration { configuration }
}

@available(macOS 27.0, *)
struct LocalServerExecutor: LanguageModelExecutor {
    struct Configuration: Hashable, Sendable {
        let baseURL: URL
        let model: String
    }
    typealias Model = LocalServerModel

    let configuration: Configuration

    init(configuration: Configuration) throws {
        self.configuration = configuration
    }

    func prewarm(model: LocalServerModel, transcript: Transcript) {}

    func respond(
        to request: LanguageModelExecutorGenerationRequest,
        model: LocalServerModel,
        streamingInto channel: LanguageModelExecutorGenerationChannel
    ) async throws {
        var messages: [[String: String]] = []
        for entry in request.transcript {
            switch entry {
            case .instructions(let instructions):
                messages.append(["role": "system", "content": Self.text(instructions.segments)])
            case .prompt(let prompt):
                messages.append(["role": "user", "content": Self.text(prompt.segments)])
            case .response(let response):
                messages.append(["role": "assistant", "content": Self.text(response.segments)])
            default:
                continue
            }
        }
        if let schema = request.schema {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let json = String(data: try encoder.encode(schema), encoding: .utf8) ?? "{}"
            let rule = "Reply with one JSON object that matches this JSON schema, and nothing else: no prose, no code fences.\n\(json)"
            if let first = messages.firstIndex(where: { $0["role"] == "system" }) {
                messages[first]["content", default: ""] += "\n\n" + rule
            } else {
                messages.insert(["role": "system", "content": rule], at: 0)
            }
        }

        var body: [String: Any] = [
            "model": configuration.model,
            "messages": messages,
            "max_tokens": 2048,
        ]
        body["temperature"] = request.generationOptions.temperature ?? 0.0

        var urlRequest = URLRequest(url: configuration.baseURL.appendingPathComponent("v1/chat/completions"))
        urlRequest.httpMethod = "POST"
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.httpBody = try JSONSerialization.data(withJSONObject: body)
        urlRequest.timeoutInterval = 600

        let (data, _) = try await URLSession.shared.data(for: urlRequest)
        guard let reply = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = reply["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let content = message["content"] as? String
        else {
            throw LocalServerError.unreadableReply(String(data: data, encoding: .utf8)?.prefix(400).description ?? "")
        }
        let usage = reply["usage"] as? [String: Any]
        let outputTokens = usage?["completion_tokens"] as? Int ?? content.count / 4
        let text = request.schema == nil ? content : Self.jsonObject(in: content)
        await channel.send(.response(action: .appendText(text, tokenCount: outputTokens)))
    }

    static func text(_ segments: [Transcript.Segment]) -> String {
        segments.compactMap { segment -> String? in
            switch segment {
            case .text(let text): return text.content
            case .structure(let structure): return structure.content.jsonString
            default: return nil
            }
        }.joined(separator: "\n")
    }

    /// The outermost JSON object in a reply, without the code fences or reasoning a model may
    /// wrap it in.
    static func jsonObject(in reply: String) -> String {
        var text = reply
        if let end = text.range(of: "</think>") { text = String(text[end.upperBound...]) }
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start < end else {
            return text
        }
        return String(text[start...end])
    }
}

enum LocalServerError: Error, CustomStringConvertible {
    case unreadableReply(String)
    var description: String {
        switch self {
        case .unreadableReply(let body): "the local model server sent an unreadable reply: \(body)"
        }
    }
}

/// Puts the local model behind every session when `JOBELL_MODEL_URL` is set.
func installLocalModelIfRequested() {
    let environment = ProcessInfo.processInfo.environment
    guard let raw = environment["JOBELL_MODEL_URL"], let url = URL(string: raw) else { return }
    guard #available(macOS 27.0, *) else { fail("JOBELL_MODEL_URL needs macOS 27") }
    let name = environment["JOBELL_MODEL_NAME"] ?? "local"
    let model = LocalServerModel(configuration: .init(baseURL: url, model: name))
    ModelSessions.modelName = name
    // Comma-separated codes the model reads, e.g. "en,id". Unset keeps the system model's list,
    // so a run is only widened when the experiment says so.
    if let codes = environment["JOBELL_MODEL_LANGUAGES"] {
        ModelSessions.languageCodes = Set(codes.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) })
    }
    ModelSessions.factory = { instructions in
        LanguageModelSession(model: model, instructions: instructions)
    }
}
