import Foundation

/// Ollama NDJSON streaming for safe conversational replies only.
/// No tool execution, file writes, or public network connections. Display
/// incoming text as a draft, only commit to history after done:true arrives.
@MainActor
enum JarvisOllamaTextStream {
    private struct Chunk: Decodable {
        struct Message: Decodable {
            let content: String?
            let toolCalls: [EmptyCall]?
            enum CodingKeys: String, CodingKey {
                case content
                case toolCalls = "tool_calls"
            }
        }
        struct EmptyCall: Decodable {}
        let message: Message?
        let done: Bool?
        let error: String?
    }

    static func receive(
        request: URLRequest,
        session: URLSession,
        maxReplyChars: Int = 450,
        onPartial: @MainActor (String) -> Void
    ) async throws -> String {
        // 2026-12-06 맥 음성 대화는 Claude Opus 5.5 낮음. 2026-12-07 Qwen을 지워서 안 되면 실패로 돌려준다.
        if let claude = try await EidisLLM.stream(request, tier: .opusLow,
                                                   maxChars: max(1, min(maxReplyChars, 1200)), onPartial: onPartial) {
            return claude
        }
        throw URLError(.cannotConnectToHost)
    }
}
