import CohereTranscribeASR
import Foundation

public enum CohereV2Variant: String, CaseIterable, Sendable {
    case full = "2b"
    case nano = "nano"

    public var modelId: String {
        switch self {
        case .full: return "aufklarer/Cohere-Transcribe-2-2B-MLX-8bit"
        case .nano: return "aufklarer/Cohere-Transcribe-2-Nano-MLX-8bit"
        }
    }

    public var displayName: String {
        switch self {
        case .full: return "Cohere Transcribe 2"
        case .nano: return "Cohere Transcribe 2 Nano"
        }
    }

    /// Peso relativo rispetto a diarizzazione + VAD (~180 MB) durante `--prepare`.
    public var downloadWeight: Double {
        switch self {
        case .full: return 0.93 // ~2,57 GB su ~2,75 GB totali
        case .nano: return 0.76 // ~565 MB su ~745 MB totali
        }
    }

    /// Risolve un alias CLI ("2b", "full", "nano") o restituisce un repo Hugging Face / percorso locale.
    public static func resolveModelId(_ spec: String?) -> (modelId: String, variant: CohereV2Variant?) {
        let trimmed = (spec ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        switch trimmed.lowercased() {
        case "", "2b", "full", "cohere-transcribe-2", "cohere-transcribe-2.0":
            return (CohereV2Variant.full.modelId, .full)
        case "nano", "450m", "cohere-transcribe-2-nano", "cohere-transcribe-2.0-nano":
            return (CohereV2Variant.nano.modelId, .nano)
        default:
            if trimmed == CohereV2Variant.full.modelId { return (trimmed, .full) }
            if trimmed == CohereV2Variant.nano.modelId { return (trimmed, .nano) }
            return (trimmed, nil)
        }
    }
}

public enum CohereV2TranscriptMode: String, CaseIterable, Sendable {
    case clean
    case verbatim

    public static func resolve(_ spec: String?) -> CohereV2TranscriptMode {
        switch (spec ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "verbatim": return .verbatim
        default: return .clean
        }
    }
}

public struct CohereV2TimedWord: Sendable, Equatable, Codable {
    public let word: String
    public let start: Double
    public let end: Double
    public let hasLeadingSpace: Bool

    public init(word: String, start: Double, end: Double, hasLeadingSpace: Bool = true) {
        self.word = word
        self.start = start
        self.end = end
        self.hasLeadingSpace = hasLeadingSpace
    }
}

public struct CohereV2Transcription: Sendable, Equatable {
    public let text: String
    public let words: [CohereV2TimedWord]
    public let language: String

    public init(text: String, words: [CohereV2TimedWord], language: String) {
        self.text = text
        self.words = words
        self.language = language
    }
}

public struct CohereV2RoPEConfig: Decodable, Sendable {
    public let ropeTheta: Float

    enum CodingKeys: String, CodingKey {
        case ropeTheta = "rope_theta"
    }
}

public struct CohereV2EncoderConfig: Decodable, Sendable {
    public let hiddenSize: Int
    public let numHiddenLayers: Int
    public let numAttentionHeads: Int
    public let headDim: Int
    public let intermediateSize: Int
    public let attentionBias: Bool
    public let attentionOutputBias: Bool
    public let mlpBias: Bool
    public let rmsNormEps: Float
    public let ropeTheta: Float
    public let convolutionBias: Bool
    public let convKernelSize: Int
    public let subsamplingFactor: Int
    public let subsamplingConvChannels: Int
    public let subsamplingConvKernelSize: Int
    public let subsamplingConvStride: Int
    public let numMelBins: Int
    public let feedForwardResidualScale: Float

    enum CodingKeys: String, CodingKey {
        case hiddenSize = "hidden_size"
        case numHiddenLayers = "num_hidden_layers"
        case numAttentionHeads = "num_attention_heads"
        case headDim = "head_dim"
        case intermediateSize = "intermediate_size"
        case attentionBias = "attention_bias"
        case attentionOutputBias = "attention_output_bias"
        case mlpBias = "mlp_bias"
        case rmsNormEps = "rms_norm_eps"
        case ropeParameters = "rope_parameters"
        case convolutionBias = "convolution_bias"
        case convKernelSize = "conv_kernel_size"
        case subsamplingFactor = "subsampling_factor"
        case subsamplingConvChannels = "subsampling_conv_channels"
        case subsamplingConvKernelSize = "subsampling_conv_kernel_size"
        case subsamplingConvStride = "subsampling_conv_stride"
        case numMelBins = "num_mel_bins"
        case feedForwardResidualScale = "feed_forward_residual_scale"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        hiddenSize = try c.decode(Int.self, forKey: .hiddenSize)
        numHiddenLayers = try c.decode(Int.self, forKey: .numHiddenLayers)
        numAttentionHeads = try c.decode(Int.self, forKey: .numAttentionHeads)
        headDim = try c.decodeIfPresent(Int.self, forKey: .headDim) ?? (hiddenSize / max(1, numAttentionHeads))
        intermediateSize = try c.decode(Int.self, forKey: .intermediateSize)
        attentionBias = try c.decodeIfPresent(Bool.self, forKey: .attentionBias) ?? false
        attentionOutputBias = try c.decodeIfPresent(Bool.self, forKey: .attentionOutputBias) ?? true
        mlpBias = try c.decodeIfPresent(Bool.self, forKey: .mlpBias) ?? true
        rmsNormEps = try c.decodeIfPresent(Float.self, forKey: .rmsNormEps) ?? 1e-6
        ropeTheta = try c.decodeIfPresent(CohereV2RoPEConfig.self, forKey: .ropeParameters)?.ropeTheta ?? 10_000
        convolutionBias = try c.decodeIfPresent(Bool.self, forKey: .convolutionBias) ?? true
        convKernelSize = try c.decodeIfPresent(Int.self, forKey: .convKernelSize) ?? 9
        subsamplingFactor = try c.decodeIfPresent(Int.self, forKey: .subsamplingFactor) ?? 8
        subsamplingConvChannels = try c.decodeIfPresent(Int.self, forKey: .subsamplingConvChannels) ?? 256
        subsamplingConvKernelSize = try c.decodeIfPresent(Int.self, forKey: .subsamplingConvKernelSize) ?? 3
        subsamplingConvStride = try c.decodeIfPresent(Int.self, forKey: .subsamplingConvStride) ?? 2
        numMelBins = try c.decodeIfPresent(Int.self, forKey: .numMelBins) ?? 128
        feedForwardResidualScale = try c.decodeIfPresent(Float.self, forKey: .feedForwardResidualScale) ?? 0.5
    }
}

public struct CohereV2DecoderConfig: Decodable, Sendable {
    public let vocabSize: Int
    public let hiddenSize: Int
    public let numHiddenLayers: Int
    public let numAttentionHeads: Int
    public let numKeyValueHeads: Int
    public let headDim: Int
    public let intermediateSize: Int
    public let rmsNormEps: Float
    public let ropeTheta: Float
    public let attentionBias: Bool
    public let mlpBias: Bool
    public let maxPositionEmbeddings: Int
    public let encoderHiddenSize: Int

    enum CodingKeys: String, CodingKey {
        case vocabSize = "vocab_size"
        case hiddenSize = "hidden_size"
        case numHiddenLayers = "num_hidden_layers"
        case numAttentionHeads = "num_attention_heads"
        case numKeyValueHeads = "num_key_value_heads"
        case headDim = "head_dim"
        case intermediateSize = "intermediate_size"
        case rmsNormEps = "rms_norm_eps"
        case ropeParameters = "rope_parameters"
        case attentionBias = "attention_bias"
        case mlpBias = "mlp_bias"
        case maxPositionEmbeddings = "max_position_embeddings"
        case encoderHiddenSize = "encoder_hidden_size"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        vocabSize = try c.decode(Int.self, forKey: .vocabSize)
        hiddenSize = try c.decode(Int.self, forKey: .hiddenSize)
        numHiddenLayers = try c.decode(Int.self, forKey: .numHiddenLayers)
        numAttentionHeads = try c.decode(Int.self, forKey: .numAttentionHeads)
        numKeyValueHeads = try c.decodeIfPresent(Int.self, forKey: .numKeyValueHeads) ?? numAttentionHeads
        headDim = try c.decodeIfPresent(Int.self, forKey: .headDim) ?? (hiddenSize / max(1, numAttentionHeads))
        intermediateSize = try c.decode(Int.self, forKey: .intermediateSize)
        rmsNormEps = try c.decodeIfPresent(Float.self, forKey: .rmsNormEps) ?? 1e-6
        ropeTheta = try c.decodeIfPresent(CohereV2RoPEConfig.self, forKey: .ropeParameters)?.ropeTheta ?? 10_000
        attentionBias = try c.decodeIfPresent(Bool.self, forKey: .attentionBias) ?? false
        mlpBias = try c.decodeIfPresent(Bool.self, forKey: .mlpBias) ?? false
        maxPositionEmbeddings = try c.decodeIfPresent(Int.self, forKey: .maxPositionEmbeddings) ?? 4096
        encoderHiddenSize = try c.decode(Int.self, forKey: .encoderHiddenSize)
    }
}

public struct CohereV2AlignmentConfig: Decodable, Sendable, Equatable {
    public let timestampLayer: Int?
    public let vocabSize: Int?
    public let boundaryLayer: Int?
    public let hiddenSize: Int
    public let kernelSize: Int
    public let dilations: [Int]

    enum CodingKeys: String, CodingKey {
        case timestampLayer = "word_timestamp_layer"
        case vocabSize = "vocab_size"
        case boundaryLayer = "word_boundary_layer"
        case hiddenSize = "hidden_size"
        case kernelSize = "kernel_size"
        case dilations = "word_boundary_dilations"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        timestampLayer = try c.decodeIfPresent(Int.self, forKey: .timestampLayer)
        vocabSize = try c.decodeIfPresent(Int.self, forKey: .vocabSize)
        boundaryLayer = try c.decodeIfPresent(Int.self, forKey: .boundaryLayer)
        hiddenSize = try c.decodeIfPresent(Int.self, forKey: .hiddenSize) ?? 256
        kernelSize = try c.decodeIfPresent(Int.self, forKey: .kernelSize) ?? 5
        dilations = try c.decodeIfPresent([Int].self, forKey: .dilations) ?? [1, 2, 4, 8]
    }
}

public struct CohereV2Config: Decodable, Sendable {
    public struct Quantization: Decodable, Sendable {
        public let bits: Int
        public let groupSize: Int
        public let mode: String?

        enum CodingKeys: String, CodingKey {
            case bits
            case groupSize = "group_size"
            case mode
        }
    }

    public let modelType: String
    public let vocabSize: Int
    public let encoderConfig: CohereV2EncoderConfig
    public let decoderConfig: CohereV2DecoderConfig
    public let alignmentConfig: CohereV2AlignmentConfig?
    public let decoderStartTokenId: Int
    public let eosTokenId: Int
    public let tieWordEmbeddings: Bool
    public let quantization: Quantization?
    public let quantizationConfig: Quantization?

    enum CodingKeys: String, CodingKey {
        case modelType = "model_type"
        case vocabSize = "vocab_size"
        case encoderConfig = "encoder_config"
        case decoderConfig = "decoder_config"
        case alignmentConfig = "alignment_head_config"
        case decoderStartTokenId = "decoder_start_token_id"
        case eosTokenId = "eos_token_id"
        case tieWordEmbeddings = "tie_word_embeddings"
        case quantization
        case quantizationConfig = "quantization_config"
    }

    public static func decode(_ data: Data) throws -> Self {
        let config = try JSONDecoder().decode(Self.self, from: data)
        let enc = config.encoderConfig
        let dec = config.decoderConfig
        guard config.modelType == "cohere_asr_v2",
              enc.subsamplingFactor == 8,
              enc.subsamplingConvStride == 2,
              enc.subsamplingConvKernelSize == 3,
              enc.numMelBins >= enc.subsamplingFactor,
              enc.numMelBins.isMultiple(of: enc.subsamplingFactor),
              enc.numAttentionHeads > 0,
              enc.hiddenSize > 0,
              enc.subsamplingConvChannels > 0,
              enc.numHiddenLayers > 0,
              enc.intermediateSize > 0,
              enc.convKernelSize > 0,
              !enc.convKernelSize.isMultiple(of: 2),
              dec.encoderHiddenSize == enc.hiddenSize,
              dec.hiddenSize > 0,
              dec.numHiddenLayers > 0,
              dec.intermediateSize > 0,
              dec.numKeyValueHeads > 0,
              dec.numAttentionHeads > 0,
              dec.numAttentionHeads.isMultiple(of: dec.numKeyValueHeads),
              dec.headDim > 0,
              dec.vocabSize > 0,
              dec.maxPositionEmbeddings > 6,
              (0..<dec.vocabSize).contains(config.eosTokenId),
              (0..<dec.vocabSize).contains(config.decoderStartTokenId) else {
            throw CohereTranscribeError.incompatibleCheckpoint(config.modelType)
        }
        if let align = config.alignmentConfig {
            let indices = [align.timestampLayer, align.boundaryLayer].compactMap { $0 }
            guard indices.allSatisfy((0..<enc.numHiddenLayers).contains) else {
                throw CohereTranscribeError.incompatibleCheckpoint("alignment_head_config layer out of range")
            }
        }
        return config
    }
}

public struct CohereV2ProcessorConfig: Decodable, Sendable {
    public static let supportedLanguages: Set<String> = [
        "ar", "de", "el", "en", "es", "fr", "it", "ja", "ko", "nl", "pl", "pt", "vi", "zh",
    ]

    public struct FeatureExtractor: Decodable, Sendable {
        public let samplingRate: Int
        public let nFft: Int
        public let winLength: Int
        public let hopLength: Int
        public let featureSize: Int
        public let maxAudioClipS: Int
        public let overlapChunkSecond: Double

        enum CodingKeys: String, CodingKey {
            case samplingRate = "sampling_rate"
            case nFft = "n_fft"
            case winLength = "win_length"
            case hopLength = "hop_length"
            case featureSize = "feature_size"
            case maxAudioClipS = "max_audio_clip_s"
            case overlapChunkSecond = "overlap_chunk_second"
        }
    }

    public struct PromptSlots: Decodable, Sendable {
        public struct Language: Decodable, Sendable {
            public let values: [String]
            public let auto: String
        }
        public let language: Language
    }

    public let featureExtractor: FeatureExtractor
    public let promptTemplate: [String]
    public let promptSlots: PromptSlots
    public let wordBoundaryWindowFrames: Int
    public let wordBoundaryPenalty: Double
    public let wordBoundaryMinDurationFrames: Int

    enum CodingKeys: String, CodingKey {
        case featureExtractor = "feature_extractor"
        case promptTemplate = "prompt_template"
        case promptSlots = "prompt_slots"
        case wordBoundaryWindowFrames = "word_boundary_window_frames"
        case wordBoundaryPenalty = "word_boundary_penalty"
        case wordBoundaryMinDurationFrames = "word_boundary_min_duration_frames"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        featureExtractor = try c.decode(FeatureExtractor.self, forKey: .featureExtractor)
        promptTemplate = try c.decode([String].self, forKey: .promptTemplate)
        promptSlots = try c.decode(PromptSlots.self, forKey: .promptSlots)
        wordBoundaryWindowFrames = try c.decodeIfPresent(Int.self, forKey: .wordBoundaryWindowFrames) ?? 48
        wordBoundaryPenalty = try c.decodeIfPresent(Double.self, forKey: .wordBoundaryPenalty) ?? 0.05
        wordBoundaryMinDurationFrames = try c.decodeIfPresent(Int.self, forKey: .wordBoundaryMinDurationFrames) ?? 6
    }

    public static func decode(_ data: Data) throws -> Self {
        let config = try JSONDecoder().decode(Self.self, from: data)
        let audio = config.featureExtractor
        guard audio.samplingRate > 0, audio.hopLength > 0,
              audio.winLength > 0, audio.nFft >= audio.winLength,
              audio.maxAudioClipS > 0, audio.overlapChunkSecond.isFinite,
              audio.overlapChunkSecond >= 0,
              audio.overlapChunkSecond < Double(audio.maxAudioClipS),
              !config.promptTemplate.isEmpty else {
            throw CohereTranscribeError.incompatibleCheckpoint("processor_config.json")
        }
        return config
    }

    public static func normalizeLanguageCode(_ language: String?) -> String? {
        guard let raw = language?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !raw.isEmpty, raw != "auto", raw != "unklang" else {
            return nil
        }
        let code = raw.split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map(String.init) ?? raw
        let aliases: [String: String] = [
            "english": "en", "french": "fr", "german": "de", "spanish": "es",
            "italian": "it", "portuguese": "pt", "dutch": "nl", "polish": "pl",
            "greek": "el", "arabic": "ar", "japanese": "ja", "chinese": "zh",
            "vietnamese": "vi", "korean": "ko",
        ]
        return aliases[code] ?? code
    }

    public func resolvedLanguageSlot(for language: String?) -> String {
        guard let code = Self.normalizeLanguageCode(language),
              promptSlots.language.values.contains(code) else {
            return promptSlots.language.auto
        }
        return code
    }

    public func prompt(language: String?, mode: CohereV2TranscriptMode) -> [String] {
        let resolved = resolvedLanguageSlot(for: language)
        return promptTemplate.map {
            $0.replacingOccurrences(of: "{language}", with: resolved)
                .replacingOccurrences(of: "{transcript_mode}", with: mode.rawValue)
        }
    }
}
