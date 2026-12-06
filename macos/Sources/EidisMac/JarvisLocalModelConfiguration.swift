import Foundation

/// The 27B model was removed after confirmed RAM pressure on a 24GB Mac.
/// All JARVIS Ollama call sites now use the verified 9B model only.
enum JarvisLocalModelConfiguration {
    static let defaultModel = "qwen3.5:9b-q4_K_M"
    static var selectedModel: String { defaultModel }
    // Every Ollama call must send the same num_ctx: a different value makes
    // Ollama reload the model (measured 1.2-1.5s per switch on this Mac).
    static let contextLength = 6144
    // 2026-12-06: Qwen은 Claude가 안 될 때만 쓰는 예비 → 부를 때 올라오고 5분 쉬면 내려간다 (맥 RAM 5GB 비움).
    static let keepAlive = "5m"
}
