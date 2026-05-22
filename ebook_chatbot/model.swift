import Foundation

enum Model: CaseIterable {
    case qwen

    var fileName: String {
        switch self {
        case .qwen:
            return "qwen"
        }
    }

    var topK: Int32 { 40 }
    var topP: Float { 0.95 }
    var temperature: Float { 0.7 }

    func modelPath() throws -> String {
        guard let path = Bundle.main.path(forResource: fileName, ofType: "task") else {
            throw NSError(
                domain: "ModelLoadingError",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Model file not found in bundle"]
            )
        }
        return path
    }
}
