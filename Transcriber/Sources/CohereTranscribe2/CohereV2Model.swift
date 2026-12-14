// Inferenza MLX su Apple Silicon per Cohere Transcribe 2 (2B) e Cohere Transcribe 2 Nano (450M).
import AudioCommon
import CohereTranscribeASR
import Foundation
import MLX
import MLXNN
import Tokenizers

public final class CohereV2Model: Module, SpeechRecognitionModel, @unchecked Sendable {
    public static let defaultModelId = CohereV2Variant.full.modelId
    private static let upstreamIds: Set<String> = [
        "CohereLabs/cohere-transcribe-2.0",
        "CohereLabs/cohere-transcribe-2.0-nano",
    ]
    private static let supportedQuantizationBits = Set([2, 3, 4, 5, 6, 8])
    private static let tokenizerFiles = ["tokenizer.json", "tokenizer_config.json", "processor_config.json"]

    public let config: CohereV2Config
    public let processor: CohereV2ProcessorConfig
    public let inputSampleRate: Int

    @ModuleInfo(key: "model") var backbone: CohereV2Backbone
    @ModuleInfo(key: "proj_out") var projOut: Linear?
    @ModuleInfo(key: "word_timestamp_head") var wordTimestampHead: Conv1d?
    @ModuleInfo(key: "word_boundary_head") var wordBoundaryHead: CohereV2BoundaryHead?

    private let tokenizer: any Tokenizers.Tokenizer
    private let wordAligner: CohereV2WordAligner?
    private let frontend: CohereAudioFrontend

    public var supportsWordTimestamps: Bool {
        wordTimestampHead != nil && wordBoundaryHead != nil && wordAligner != nil
    }

    public init(
        config: CohereV2Config,
        processor: CohereV2ProcessorConfig,
        tokenizer: any Tokenizers.Tokenizer,
        wordAligner: CohereV2WordAligner? = nil
    ) {
        self.config = config
        self.processor = processor
        self.tokenizer = tokenizer
        self.wordAligner = wordAligner
        let audio = processor.featureExtractor
        self.inputSampleRate = audio.samplingRate
        self.frontend = CohereAudioFrontend(
            sampleRate: audio.samplingRate, nFFT: audio.nFft, winLength: audio.winLength,
            hopLength: audio.hopLength, melBins: audio.featureSize)
        _backbone.wrappedValue = CohereV2Backbone(config)
        if !config.tieWordEmbeddings {
            _projOut.wrappedValue = Linear(config.decoderConfig.hiddenSize, config.vocabSize, bias: false)
        }
        if let alignment = config.alignmentConfig,
           alignment.timestampLayer != nil,
           let vocabSize = alignment.vocabSize, vocabSize > 0 {
            _wordTimestampHead.wrappedValue = Conv1d(
                inputChannels: config.encoderConfig.hiddenSize, outputChannels: vocabSize, kernelSize: 1)
        }
        if let alignment = config.alignmentConfig, alignment.boundaryLayer != nil {
            _wordBoundaryHead.wrappedValue = CohereV2BoundaryHead(config, alignment: alignment)
        }
    }

    // MARK: - Caricamento pesi e download

    public static func load(
        _ modelPath: String = defaultModelId,
        offlineMode: Bool = false,
        progressHandler: ((Double) -> Void)? = nil
    ) async throws -> CohereV2Model {
        let resolved = CohereV2Variant.resolveModelId(modelPath).modelId
        let local = URL(fileURLWithPath: NSString(string: resolved).expandingTildeInPath)
        if FileManager.default.fileExists(atPath: local.path) {
            return try await fromDirectory(local)
        }
        let directory = try HuggingFaceDownloader.getCacheDirectory(for: resolved)
        if upstreamIds.contains(resolved) {
            try await HuggingFaceDownloader.downloadFiles(
                modelId: resolved, to: directory,
                files: ["config.json", "model.safetensors"] + tokenizerFiles,
                offlineMode: offlineMode, progressHandler: progressHandler)
        } else {
            try await HuggingFaceDownloader.downloadWeights(
                modelId: resolved, to: directory, additionalFiles: tokenizerFiles,
                offlineMode: offlineMode, progressHandler: progressHandler)
        }
        return try await fromDirectory(directory)
    }

    public static func isCached(_ modelPath: String = defaultModelId) -> Bool {
        let resolved = CohereV2Variant.resolveModelId(modelPath).modelId
        let local = URL(fileURLWithPath: NSString(string: resolved).expandingTildeInPath)
        if FileManager.default.fileExists(atPath: local.path) {
            return HuggingFaceDownloader.weightsExist(in: local)
        }
        guard let dir = try? HuggingFaceDownloader.getCacheDirectory(for: resolved) else { return false }
        let hasTokenizer = tokenizerFiles.allSatisfy {
            FileManager.default.fileExists(atPath: dir.appendingPathComponent($0).path)
        }
        return hasTokenizer && HuggingFaceDownloader.weightsExist(in: dir)
    }

    public static func fromDirectory(_ directory: URL) async throws -> CohereV2Model {
        let config = try CohereV2Config.decode(
            Data(contentsOf: directory.appendingPathComponent("config.json")))
        let processor = try CohereV2ProcessorConfig.decode(
            Data(contentsOf: directory.appendingPathComponent("processor_config.json")))
        let tokenizer = try await AutoTokenizer.from(modelFolder: directory)
        guard processor.featureExtractor.featureSize == config.encoderConfig.numMelBins,
              processor.prompt(language: nil, mode: .verbatim).allSatisfy({
                  tokenizer.convertTokenToId($0) != nil
              }),
              tokenizer.convertTokenToId(processor.promptTemplate[0]) == config.decoderStartTokenId else {
            throw CohereTranscribeError.incompatibleCheckpoint("processor_config.json or tokenizer.json")
        }

        let files = try FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil
        ).filter {
            $0.pathExtension == "safetensors" && $0.lastPathComponent.hasPrefix("model")
        }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        guard !files.isEmpty else { throw CohereTranscribeError.noWeights(directory) }

        var rawWeights: [String: MLXArray] = [:]
        for file in files {
            rawWeights.merge(try MLX.loadArrays(url: file)) { _, new in new }
        }

        let aligner: CohereV2WordAligner?
        let tokJSONURL = directory.appendingPathComponent("tokenizer.json")
        if config.alignmentConfig?.timestampLayer != nil,
           config.alignmentConfig?.boundaryLayer != nil,
           let tokData = try? Data(contentsOf: tokJSONURL) {
            aligner = try? CohereV2WordAligner(tokenizer: tokenizer, tokenizerJSON: tokData)
        } else {
            aligner = nil
        }

        let model = CohereV2Model(
            config: config, processor: processor, tokenizer: tokenizer, wordAligner: aligner)
        let expectedShapes = Dictionary(
            uniqueKeysWithValues: model.parameters().flattened().map { ($0.0, $0.1.shape) })
        let weights = Self.normalizeWeights(
            rawWeights,
            tieWordEmbeddings: config.tieWordEmbeddings,
            timestampLayer: config.alignmentConfig?.timestampLayer,
            hasAlignmentHeads: model.wordTimestampHead != nil || model.wordBoundaryHead != nil,
            expectedShapes: expectedShapes)

        if let quant = config.quantization ?? config.quantizationConfig {
            guard supportedQuantizationBits.contains(quant.bits), quant.groupSize > 0 else {
                throw CohereTranscribeError.invalidQuantization(bits: quant.bits, groupSize: quant.groupSize)
            }
            guard quant.mode == nil || quant.mode == "affine" else {
                throw CohereTranscribeError.incompatibleCheckpoint("quantization mode")
            }
            MLXNN.quantize(model: model) { path, _ in
                path.hasPrefix("word_boundary_head") || path.hasPrefix("word_timestamp_head")
                    || weights["\(path).scales"] == nil ? nil : (quant.groupSize, quant.bits, .affine)
            }
        }
        try model.update(parameters: ModuleParameters.unflattened(weights), verify: .all)
        model.train(false)
        eval(model)
        return model
    }

    /// Normalizza i nomi e i layout dei tensori sia per i bundle MLX (aufklarer / mlx-community)
    /// sia per i checkpoint upstream Hugging Face (CohereLabs/cohere-transcribe-2.0*).
    public static func normalizeWeights(
        _ weights: [String: MLXArray],
        tieWordEmbeddings: Bool,
        timestampLayer: Int?,
        hasAlignmentHeads: Bool = true,
        expectedShapes: [String: [Int]] = [:]
    ) -> [String: MLXArray] {
        let encoderNames = [
            ("encoder.pre_encode.conv.", "encoder.subsampler.layers."),
            ("encoder.pre_encode.out.", "encoder.subsampler.linear."),
            ("encoder.final_norm.", "encoder.out_norm."),
            (".self_attn.linear_q.", ".self_attn.q_proj."),
            (".self_attn.linear_k.", ".self_attn.k_proj."),
            (".self_attn.linear_v.", ".self_attn.v_proj."),
            (".self_attn.linear_out.", ".self_attn.o_proj."),
            (".conv.batch_norm.", ".conv.norm."),
        ]
        let decoderNames = [
            ("transf_decoder._decoder.", "model.decoder."),
            (".embedding.token_embedding.", ".embed_tokens."),
            (".encoder_bridge.", ".proj."),
            ("model.decoder.final_norm.", "model.decoder.norm."),
            (".self_norm.", ".input_layernorm."),
            (".self_attention.", ".self_attn."),
            (".cross_norm.", ".post_attention_layernorm."),
            (".cross_attention.", ".encoder_attn."),
            (".ffn_norm.", ".final_layernorm."),
            (".ffn.", ".mlp."),
        ]
        var result: [String: MLXArray] = [:]
        for (original, tensor) in weights {
            if original.hasPrefix("preprocessor.") || original.hasSuffix(".num_batches_tracked")
                || (tieWordEmbeddings && original.hasPrefix("proj_out.")) {
                continue
            }

            var key = original
            if key.hasPrefix("encoder.") {
                key = "model." + encoderNames.reduce(key) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
            } else if key.hasPrefix("transf_decoder._decoder.") {
                key = decoderNames.reduce(key) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
            } else if key.hasPrefix("aux_ctc.heads.") {
                key = key.replacingOccurrences(
                    of: #"aux_ctc\.heads\.(\d+)\.net\.1\."#,
                    with: "word_timestamp_head.$1.", options: .regularExpression)
            } else if key.hasPrefix("aux_ctc.boundary_head.") {
                key = key.replacingOccurrences(of: "aux_ctc.boundary_head.", with: "word_boundary_head.")
                    .replacingOccurrences(of: ".enc_proj.", with: ".encoder_projection.")
                    .replacingOccurrences(of: ".mel_proj.", with: ".mel_projection.")
                    .replacingOccurrences(of: ".pw.", with: ".pointwise_conv.")
                    .replacingOccurrences(of: ".out.", with: ".classifier.")
                if key == "word_boundary_head.sub" { key = "word_boundary_head.subframe_embeddings" }
            }

            if key.hasPrefix("model.encoder.subsampler.layers.") {
                key = key.replacingOccurrences(
                    of: "model.encoder.subsampler.layers.", with: "model.encoder.subsampler.conv")
            }

            if key.hasPrefix("word_timestamp_head.") {
                guard hasAlignmentHeads, let layer = timestampLayer else { continue }
                let prefix = "word_timestamp_head.\(layer)."
                if key.hasPrefix(prefix) {
                    key = "word_timestamp_head." + key.dropFirst(prefix.count)
                } else if !key.hasPrefix("word_timestamp_head.weight") && !key.hasPrefix("word_timestamp_head.bias") {
                    continue
                }
            } else if key.hasPrefix("word_boundary_head."), !hasAlignmentHeads {
                continue
            }

            var value = tensor
            if let expected = expectedShapes[key], expected != value.shape {
                if value.ndim == 3 {
                    value = value.transposed(0, 2, 1)
                } else if value.ndim == 4 {
                    value = value.transposed(0, 2, 3, 1)
                }
            }
            if key.hasPrefix("word_boundary_head.") || key.hasPrefix("word_timestamp_head.") {
                value = value.asType(.float32)
            }
            result[key] = value
        }
        return result
    }

    // MARK: - Trascrizione e timestamp parola per parola

    public func transcribe(audio: [Float], sampleRate: Int, language: String?) -> String {
        transcribeDetailed(
            audio: audio, sampleRate: sampleRate, language: language,
            mode: .clean, wordTimestamps: false
        ).text
    }

    public func transcribeWithLanguage(
        audio: [Float], sampleRate: Int, language: String?
    ) -> TranscriptionResult {
        let out = transcribeDetailed(
            audio: audio, sampleRate: sampleRate, language: language,
            mode: .clean, wordTimestamps: false)
        return TranscriptionResult(text: out.text, language: out.language)
    }

    public func transcribeDetailed(
        audio: [Float],
        sampleRate: Int,
        language: String? = nil,
        mode: CohereV2TranscriptMode = .clean,
        wordTimestamps: Bool = true,
        maxTokens: Int = 1024
    ) -> CohereV2Transcription {
        let resolvedSlot = processor.resolvedLanguageSlot(for: language)
        let effectiveLang = resolvedSlot == processor.promptSlots.language.auto ? "auto" : resolvedSlot
        guard sampleRate > 0, !audio.isEmpty, maxTokens > 0 else {
            return CohereV2Transcription(text: "", words: [], language: effectiveLang)
        }
        let samples = sampleRate == inputSampleRate
            ? audio
            : AudioFileLoader.resample(audio, from: sampleRate, to: inputSampleRate)
        guard samples.count >= frontend.hopLength else {
            return CohereV2Transcription(text: "", words: [], language: effectiveLang)
        }

        let prompt = processor.prompt(language: language, mode: mode).compactMap {
            tokenizer.convertTokenToId($0)
        }
        guard prompt.count == processor.promptTemplate.count else {
            return CohereV2Transcription(text: "", words: [], language: effectiveLang)
        }
        let budget = min(maxTokens, config.decoderConfig.maxPositionEmbeddings - prompt.count)
        guard budget > 0 else {
            return CohereV2Transcription(text: "", words: [], language: effectiveLang)
        }

        let wantTimestamps = wordTimestamps && supportsWordTimestamps
        let maxClipSamples = processor.featureExtractor.maxAudioClipS * inputSampleRate
        let searchSamples = Int(processor.featureExtractor.overlapChunkSecond * Double(inputSampleRate))
        let energyWindow = max(1, inputSampleRate / 10)

        var chunkTexts: [String] = []
        var allWords: [CohereV2TimedWord] = []
        var totalScriptBalance = 0
        var position = 0
        while position < samples.count {
            let end = Self.chunkEnd(
                samples, from: position, maxClipSamples: maxClipSamples,
                searchSamples: searchSamples, energyWindow: energyWindow)
            let chunk = Array(samples[position..<end])
            let offsetSeconds = Double(position) / Double(inputSampleRate)
            let decoded = decodeChunk(
                chunk, prompt: prompt, budget: budget,
                language: effectiveLang, offset: offsetSeconds,
                timestamps: wantTimestamps)
            if !decoded.text.isEmpty {
                chunkTexts.append(decoded.text)
                totalScriptBalance += Self.scriptBalance(decoded.text)
            }
            allWords.append(contentsOf: decoded.words)
            position = end
        }

        let isCJK: Bool
        if effectiveLang == "zh" || effectiveLang == "ja" {
            isCJK = true
        } else if effectiveLang == "auto" {
            isCJK = totalScriptBalance > 0
        } else {
            isCJK = false
        }
        let joined = chunkTexts.joined(separator: isCJK ? "" : " ")
        Memory.clearCache()
        return CohereV2Transcription(text: joined, words: allWords, language: effectiveLang)
    }

    private func decodeChunk(
        _ audio: [Float],
        prompt: [Int],
        budget: Int,
        language: String,
        offset: Double,
        timestamps: Bool
    ) -> (text: String, words: [CohereV2TimedWord]) {
        let validFrames = audio.count / max(1, frontend.hopLength)
        guard validFrames > 0 else { return ("", []) }
        // `frontend.extract(audio)` ritorna `[1, mels, stftFrames]`; scartiamo il frame STFT extra
        // e trasponiamo in `[1, validFrames, mels]` per subsampler e boundary head.
        let rawMel = frontend.extract(audio)
        let valid = min(validFrames, rawMel.dim(2))
        guard valid > 0 else { return ("", []) }
        let features = rawMel[0..., 0..., 0..<valid].transposed(0, 2, 1)

        let alignment = timestamps ? config.alignmentConfig : nil
        let capture = Set([alignment?.timestampLayer, alignment?.boundaryLayer].compactMap { $0 })
        let (encoded, capturedStates) = backbone.encoder.encode(features, capture: capture)

        var cache = backbone.decoder.makeCache(encoderStates: encoded)
        var input = MLXArray(prompt.map(Int32.init)).reshaped(1, -1)
        var tokens: [Int] = []
        for _ in 0..<budget {
            let token = backbone.decoder.nextToken(input, projOut: projOut, cache: &cache)
            if token == config.eosTokenId { break }
            tokens.append(token)
            input = MLXArray([Int32(token)]).reshaped(1, 1)
        }
        let text = tokenizer.decode(tokens: tokens, skipSpecialTokens: true)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return ("", []) }

        guard timestamps,
              let alignCfg = alignment,
              let tsLayer = alignCfg.timestampLayer,
              let bdLayer = alignCfg.boundaryLayer,
              let tsHead = wordTimestampHead,
              let bdHead = wordBoundaryHead,
              let wordAligner,
              let tsState = capturedStates[tsLayer],
              let bdState = capturedStates[bdLayer] else {
            return (text, [])
        }

        let subFactor = config.encoderConfig.subsamplingFactor
        let encFrames = min(bdState.dim(1), (valid + subFactor - 1) / subFactor)
        let ctcLogits = tsHead(tsState[0..., 0..<encFrames, 0...].asType(.float32))[0]
        let boundaries = bdHead(
            bdState[0..., 0..<encFrames, 0...].asType(.float32),
            features: features.asType(.float32))[0]
        let alignLanguage = (language == "auto" && Self.scriptBalance(text) > 0) ? "zh" : language
        let words = (try? wordAligner.align(
            text: text, language: alignLanguage, logits: ctcLogits, boundaries: boundaries,
            length: valid, offset: offset, subsamplingFactor: subFactor,
            window: processor.wordBoundaryWindowFrames,
            penalty: processor.wordBoundaryPenalty,
            minDuration: processor.wordBoundaryMinDurationFrames)) ?? []
        return (text, words)
    }

    // MARK: - Chunking su silenzi per audio > 35s

    public static func chunkEnd(
        _ samples: [Float],
        from start: Int,
        maxClipSamples: Int = 35 * 16_000,
        searchSamples: Int = 5 * 16_000,
        energyWindow: Int = 1_600
    ) -> Int {
        let total = samples.count
        let end = min(start + maxClipSamples, total)
        guard end < total, searchSamples > energyWindow, end - start > searchSamples else { return end }
        let searchStart = end - searchSamples
        var best = searchStart
        var lowest = Float.infinity
        for offset in stride(from: 0, to: searchSamples - energyWindow, by: energyWindow) {
            let pos = searchStart + offset
            var sumSq: Float = 0
            for i in pos..<(pos + energyWindow) {
                sumSq += samples[i] * samples[i]
            }
            let meanSq = sumSq / Float(energyWindow)
            if meanSq < lowest {
                lowest = meanSq
                best = pos
            }
        }
        return best > start ? best : end
    }

    public static func scriptBalance(_ text: String) -> Int {
        text.unicodeScalars.reduce(0) { balance, scalar in
            switch scalar.properties.generalCategory {
            case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter:
                return balance + (isChineseOrJapanese(scalar) ? 1 : -1)
            default:
                return balance
            }
        }
    }

    private static func isChineseOrJapanese(_ scalar: Unicode.Scalar) -> Bool {
        let ranges: [ClosedRange<UInt32>] = [
            0x4E00...0x9FFF, 0x3400...0x4DBF, 0x20000...0x2A6DF, 0x2A700...0x2B73F,
            0x2B740...0x2B81F, 0x2B820...0x2CEAF, 0xF900...0xFAFF, 0x2F800...0x2FA1F,
            0x3040...0x309F, 0x30A0...0x30FF, 0x31F0...0x31FF, 0xFF66...0xFF9F,
        ]
        return ranges.contains { $0.contains(scalar.value) }
    }
}
