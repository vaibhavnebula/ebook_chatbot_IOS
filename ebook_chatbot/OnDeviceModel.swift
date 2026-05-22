
import Foundation
import MediaPipeTasksGenAI
import MediaPipeTasksGenAIC

/// Represents the LLM that will be used for inference.  It manages a MediaPipe `LlmInference` under the hood.
struct OnDeviceModel {
    private(set) var inference: LlmInference
    let maxTokens = 2048
    let decodeTokenOffset = 256  // Fixed typo: decdode -> decode
    let modelCategory: Model
    
    init(model: Model) throws {
        self.modelCategory = model  
        let options = LlmInference.Options(modelPath: try model.modelPath())
        options.maxTokens = maxTokens
        inference = try LlmInference(options: options)
    }
}
/// Represents a chat session using an instance of `OnDeviceModel`.  It manages a MediaPipe
/// `LlmInference.Session` under the hood and passes all response generation queries to the session.
final class Chat {
    private let model: OnDeviceModel
    private var session: LlmInference.Session
    private let systemPrompt: String?

    // UPDATED INIT: Inject system prompt ONCE at session start
    init(model: OnDeviceModel, systemPrompt: String? = nil) throws {
        self.model = model
        self.systemPrompt = systemPrompt
        
        let options = LlmInference.Session.Options()
        options.topk = Int(model.modelCategory.topK)
        options.topp = model.modelCategory.topP
        options.temperature = model.modelCategory.temperature
        
        session = try LlmInference.Session(llmInference: model.inference, options: options)
        
        // 🔑 CRITICAL: Inject system prompt using Qwen's special formatting
        // This happens ONCE and stays in session memory (never shown in UI)
        if let prompt = systemPrompt {
            // Qwen requires <|im_start|>system\n...\n<|im_end|> formatting
            let formattedSystem = "<|im_start|>system\n\(prompt)<|im_end|>"
            try? session.addQueryChunk(inputText: formattedSystem)
        }
    }

    func sendMessage(_ text: String) async throws -> AsyncThrowingStream<String, any Error> {
        try session.addQueryChunk(inputText: text)
        return session.generateResponseAsync()
    }
}
