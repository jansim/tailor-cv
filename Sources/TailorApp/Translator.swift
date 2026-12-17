import Foundation
import TailorCore
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Translates with the on-device language model of Apple Intelligence (macOS 26 and later). Nothing
/// leaves the Mac. Built with an older SDK or run on an older macOS, translation is unavailable.
enum Translator {
    /// Whether translation can be used now, and if not, why not, for Settings and help tags.
    enum Status: Equatable {
        case available
        case unavailable(String)

        var isAvailable: Bool { self == .available }
    }

    static var status: Status {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available:
                return .available
            case .unavailable(.deviceNotEligible):
                return .unavailable("This Mac doesn't support Apple Intelligence.")
            case .unavailable(.appleIntelligenceNotEnabled):
                return .unavailable("Turn on Apple Intelligence in System Settings to translate.")
            case .unavailable(.modelNotReady):
                return .unavailable("The Apple Intelligence model is still downloading. Try again later.")
            case .unavailable:
                return .unavailable("The Apple Intelligence model isn't available.")
            }
        }
        return .unavailable("Translating needs macOS 26 or later with Apple Intelligence.")
        #else
        return .unavailable("This build of Tailor was made without Apple Intelligence support.")
        #endif
    }

    /// The translation of a task's text, cleaned up for storing.
    static func translate(_ task: TranslationTask) async throws -> String {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            // A session per text: each is short, and earlier ones shouldn't fill the context.
            let session = LanguageModelSession(instructions: TranslationTask.instructions)
            do {
                let response = try await session.respond(to: task.prompt, options: GenerationOptions(temperature: 0.2))
                return task.cleaned(response.content)
            } catch let error as LanguageModelSession.GenerationError {
                throw Failure(description: describe(error))
            }
        }
        #endif
        throw Failure(description: "Translation isn't available.")
    }

    struct Failure: Error, CustomStringConvertible {
        var description: String
    }

    #if canImport(FoundationModels)
    @available(macOS 26.0, *)
    private static func describe(_ error: LanguageModelSession.GenerationError) -> String {
        switch error {
        case .unsupportedLanguageOrLocale:
            "Apple Intelligence doesn't support one of these languages yet."
        case .guardrailViolation:
            "Apple Intelligence declined to translate this text."
        case .exceededContextWindowSize:
            "The text is too long to translate at once."
        default:
            error.localizedDescription
        }
    }
    #endif
}
