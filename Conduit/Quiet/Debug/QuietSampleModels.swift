#if DEBUG
import Foundation

/// Made-up models for the sample app, which has no Hermes to ask.
enum QuietSampleModels {
    static let providers: [ProviderInfo] = [
        provider("openrouter", "OpenRouter", ["anthropic/claude-sonnet", "openai/gpt-large", "google/gemini-pro", "qwen/qwen-max"]),
        provider("anthropic", "Anthropic", ["claude-opus", "claude-sonnet", "claude-haiku"]),
        provider("xai-oauth", "xAI Grok", ["grok-latest", "grok-fast"]),
    ]

    private static func provider(_ slug: String, _ title: String, _ models: [String]) -> ProviderInfo {
        ProviderInfo(name: slug, models: models.map { ModelInfo(id: $0, label: nil, reasoningCapable: true) }, displayName: title)
    }
}
#endif
