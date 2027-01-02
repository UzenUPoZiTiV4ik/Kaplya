import Foundation

// The Blood decoder polls on the calling thread, including between generated tokens.
@_cdecl("kaplya_translation_cancelled")
func translationCancelled() -> UInt32 { Task.isCancelled ? 1 : 0 }

/// Swift configures the native library's version-specific settings. Blood runs the decoder.
enum KazakhTranslator {
    private static let backend: Void = {
        llama_log_set({ _, _, _ in }, nil)
        llama_backend_init()
    }()

    static func translate(_ plan: TranslationPlan) throws -> [String] {
        try Task.checkCancellation()
        _ = backend
        var options = llama_model_default_params()
        // Map the Q8 weights directly. Repacking the whole model costs more than a short translation.
        options.use_extra_bufts = false
        let path = KazakhPack.translation.file.path
        guard let model = llama_model_load_from_file(path, options) else { throw TextToolError.translationFailed }
        defer { llama_model_free(model) }

        var settings = llama_context_default_params()
        settings.n_ctx = 512
        settings.n_batch = 256
        settings.n_ubatch = 256
        settings.n_threads = 4
        settings.n_threads_batch = 4
        guard let context = llama_init_from_model(model, settings) else { throw TextToolError.translationFailed }
        defer { llama_free(context) }

        let capacity = max(32768, plan.bytes.count * 8)
        var output = [UInt8](repeating: 0, count: capacity)
        var ends = [UInt32](repeating: 0, count: plan.regions.count)
        let count = kaplya_kk_translate(model, context, plan.regions, plan.regions.count,
                                        plan.bytes, plan.bytes.count, &ends, plan.regions.count, &output, capacity)
        try Task.checkCancellation()
        guard count > 0 else { throw TextToolError.translationFailed }

        var start = 0
        return ends.prefix(Int(count)).map { offset in
            let end = Int(offset)
            defer { start = end }
            return String(decoding: output[start..<end], as: UTF8.self)
        }
    }
}
