import Foundation
import MLX
import MLXNN
import Tokenizers
import XCTest
@testable import CohereTranscribe2

final class CohereTranscribe2Tests: XCTestCase {
    private let nanoProcessorJSON = """
    {
      "feature_extractor": {
        "feature_extractor_type": "CohereAsrFeatureExtractor",
        "feature_size": 128,
        "sampling_rate": 16000,
        "n_fft": 512,
        "win_length": 400,
        "hop_length": 160,
        "preemphasis": 0.97,
        "padding_value": 0.0,
        "dither": 1e-05,
        "max_audio_clip_s": 35,
        "overlap_chunk_second": 5
      },
      "subsampling_factor": 8,
      "word_boundary_window_frames": 48,
      "word_boundary_penalty": 0.05,
      "word_boundary_min_duration_frames": 6,
      "prompt_template": [
        "▁",
        "<|startofcontext|>",
        "<|startoftranscript|>",
        "<|pnc|>",
        "<|{transcript_mode}|>",
        "<|{language}|>"
      ],
      "prompt_slots": {
        "language": {
          "values": ["ar","de","el","en","es","fr","it","ja","ko","nl","pl","pt","vi","zh"],
          "default": null,
          "auto": "unklang"
        }
      }
    }
    """

    private let tinyConfigJSON = """
    {
      "alignment_head_config": {
        "word_timestamp_layer": 0,
        "vocab_size": 6,
        "word_boundary_layer": 1,
        "hidden_size": 8,
        "kernel_size": 5,
        "word_boundary_dilations": [1, 2]
      },
      "model_type": "cohere_asr_v2",
      "vocab_size": 32,
      "tie_word_embeddings": true,
      "decoder_start_token_id": 5,
      "eos_token_id": 3,
      "encoder_config": {
        "hidden_size": 16,
        "num_hidden_layers": 2,
        "num_attention_heads": 2,
        "intermediate_size": 32,
        "attention_bias": false,
        "attention_output_bias": true,
        "mlp_bias": true,
        "rms_norm_eps": 1e-6,
        "rope_parameters": {"rope_theta": 10000.0},
        "convolution_bias": true,
        "conv_kernel_size": 3,
        "subsampling_factor": 8,
        "subsampling_conv_channels": 4,
        "subsampling_conv_kernel_size": 3,
        "subsampling_conv_stride": 2,
        "num_mel_bins": 16,
        "feed_forward_residual_scale": 0.5
      },
      "decoder_config": {
        "vocab_size": 32,
        "hidden_size": 8,
        "num_hidden_layers": 2,
        "num_attention_heads": 2,
        "num_key_value_heads": 1,
        "head_dim": 4,
        "intermediate_size": 16,
        "attention_bias": false,
        "mlp_bias": false,
        "rms_norm_eps": 1e-6,
        "rope_parameters": {"rope_theta": 10000.0},
        "max_position_embeddings": 64,
        "encoder_hidden_size": 16
      }
    }
    """

    func testVariantAndModeResolution() {
        XCTAssertEqual(CohereV2Variant.resolveModelId(nil).modelId, "aufklarer/Cohere-Transcribe-2-2B-MLX-8bit")
        XCTAssertEqual(CohereV2Variant.resolveModelId("2b").variant, .full)
        XCTAssertEqual(CohereV2Variant.resolveModelId("nano").modelId, "aufklarer/Cohere-Transcribe-2-Nano-MLX-8bit")
        XCTAssertEqual(CohereV2Variant.resolveModelId("nano").variant, .nano)
        XCTAssertEqual(CohereV2Variant.resolveModelId("mlx-community/cohere-transcribe-2.0-8bit").modelId,
                       "mlx-community/cohere-transcribe-2.0-8bit")
        XCTAssertEqual(CohereV2TranscriptMode.resolve(nil), .clean)
        XCTAssertEqual(CohereV2TranscriptMode.resolve("clean"), .clean)
        XCTAssertEqual(CohereV2TranscriptMode.resolve("verbatim"), .verbatim)
    }

    func testProcessorPromptsCleanVerbatimAndAutoLanguage() throws {
        let processor = try CohereV2ProcessorConfig.decode(Data(nanoProcessorJSON.utf8))
        XCTAssertEqual(processor.prompt(language: "it-IT", mode: .clean), [
            "▁", "<|startofcontext|>", "<|startoftranscript|>", "<|pnc|>", "<|clean|>", "<|it|>",
        ])
        XCTAssertEqual(processor.prompt(language: nil, mode: .clean), [
            "▁", "<|startofcontext|>", "<|startoftranscript|>", "<|pnc|>", "<|clean|>", "<|unklang|>",
        ])
        XCTAssertEqual(processor.prompt(language: "auto", mode: .verbatim), [
            "▁", "<|startofcontext|>", "<|startoftranscript|>", "<|pnc|>", "<|verbatim|>", "<|unklang|>",
        ])
        // Una lingua dell'interfaccia non tra le 14 (es. "ru" o "hi") attiva il rilevamento automatico
        XCTAssertEqual(processor.prompt(language: "ru", mode: .clean).last, "<|unklang|>")
    }

    func testNormalizeWeightsHandlesUpstreamAndMLXCheckpoints() {
        let raw: [String: MLXArray] = [
            "encoder.pre_encode.conv.0.weight": .ones([4, 1, 3, 3]),
            "transf_decoder._decoder.final_norm.weight": .ones([8]),
            "aux_ctc.heads.8.net.1.weight": .ones([10, 16, 1], dtype: .bfloat16),
            "aux_ctc.boundary_head.out.weight": .ones([2, 8, 1], dtype: .bfloat16),
            "aux_ctc.boundary_head.sub": .ones([8, 8], dtype: .bfloat16),
            "preprocessor.featurizer.window": .ones([400]),
            "proj_out.weight": .ones([32, 8]),
        ]
        let normalized = CohereV2Model.normalizeWeights(
            raw,
            tieWordEmbeddings: true,
            timestampLayer: 8,
            hasAlignmentHeads: true,
            expectedShapes: [
                "model.encoder.subsampler.conv0.weight": [4, 3, 3, 1],
                "word_timestamp_head.weight": [10, 1, 16],
                "word_boundary_head.classifier.weight": [2, 1, 8],
            ])
        XCTAssertEqual(normalized.count, 5)
        XCTAssertEqual(normalized["model.encoder.subsampler.conv0.weight"]?.shape, [4, 3, 3, 1])
        XCTAssertEqual(normalized["model.decoder.norm.weight"]?.shape, [8])
        XCTAssertEqual(normalized["word_timestamp_head.weight"]?.shape, [10, 1, 16])
        XCTAssertEqual(normalized["word_timestamp_head.weight"]?.dtype, .float32)
        XCTAssertEqual(normalized["word_boundary_head.classifier.weight"]?.shape, [2, 1, 8])
        XCTAssertEqual(normalized["word_boundary_head.subframe_embeddings"]?.dtype, .float32)
    }

    func testFromDirectoryLoadsAllWeightsWithVerifyAll() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cohere2-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let procJSON = nanoProcessorJSON.replacingOccurrences(of: "\"feature_size\": 128", with: "\"feature_size\": 16")
        try Data(tinyConfigJSON.utf8).write(to: dir.appendingPathComponent("config.json"))
        try Data(procJSON.utf8).write(to: dir.appendingPathComponent("processor_config.json"))

        let tokJSON = """
        {
          "model": {
            "type": "BPE",
            "vocab": {
              "<unk>": 0, "a": 1, "b": 2, "<|endoftext|>": 3, "▁ciao": 4, "▁": 5,
              "<|startofcontext|>": 6, "<|startoftranscript|>": 7, "<|pnc|>": 8,
              "<|clean|>": 9, "<|verbatim|>": 10, "<|unklang|>": 11, "<|it|>": 12, "<|en|>": 13
            },
            "unk_token": "<unk>",
            "merges": []
          },
          "added_tokens": [
            {"id": 0, "content": "<unk>", "special": true},
            {"id": 3, "content": "<|endoftext|>", "special": true},
            {"id": 6, "content": "<|startofcontext|>", "special": true},
            {"id": 7, "content": "<|startoftranscript|>", "special": true},
            {"id": 8, "content": "<|pnc|>", "special": true},
            {"id": 9, "content": "<|clean|>", "special": true},
            {"id": 10, "content": "<|verbatim|>", "special": true},
            {"id": 11, "content": "<|unklang|>", "special": true},
            {"id": 12, "content": "<|it|>", "special": true},
            {"id": 13, "content": "<|en|>", "special": true}
          ]
        }
        """
        try Data(tokJSON.utf8).write(to: dir.appendingPathComponent("tokenizer.json"))
        try Data(#"{"tokenizer_class":"PreTrainedTokenizerFast","unk_token":"<unk>"}"#.utf8)
            .write(to: dir.appendingPathComponent("tokenizer_config.json"))

        let cfg = try CohereV2Config.decode(Data(tinyConfigJSON.utf8))
        let proc = try CohereV2ProcessorConfig.decode(Data(procJSON.utf8))
        let tok = try await AutoTokenizer.from(modelFolder: dir)
        let templateModel = CohereV2Model(config: cfg, processor: proc, tokenizer: tok)

        // Simula i nomi presenti nei bundle MLX (`model.encoder.subsampler.layers.*` e `word_timestamp_head.0.*`)
        var arrays: [String: MLXArray] = [:]
        for (k, v) in templateModel.parameters().flattened() {
            var diskKey = k.replacingOccurrences(of: "model.encoder.subsampler.conv", with: "model.encoder.subsampler.layers.")
            if diskKey.hasPrefix("word_timestamp_head.") {
                diskKey = diskKey.replacingOccurrences(of: "word_timestamp_head.", with: "word_timestamp_head.0.")
            }
            arrays[diskKey] = v
        }
        try MLX.save(arrays: arrays, url: dir.appendingPathComponent("model.safetensors"))

        let loaded = try await CohereV2Model.fromDirectory(dir)
        XCTAssertTrue(loaded.supportsWordTimestamps)
        XCTAssertEqual(loaded.transcribeDetailed(audio: [], sampleRate: 16_000, language: nil).text, "")
    }

    func testViterbiCTCAndBoundaryRefinement() throws {
        let zeros = [Float](repeating: 0, count: 16)
        let repeated = try CohereV2WordAligner.ctcSpans(logits: zeros, classes: 4, labels: [1, 1], blank: 3)
        XCTAssertEqual(repeated.map { [$0.0, $0.1] }, [[0, 1], [2, 3]])

        var starts = [Double](repeating: -10, count: 32)
        var ends = starts
        starts[3] = 0
        starts[17] = 0
        ends[12] = 0
        ends[26] = 0
        let placed = try CohereV2WordAligner.placeBoundaries(
            startScores: starts, endScores: ends, anchors: [(0, 8), (16, 24)])
        XCTAssertEqual(placed.map { [$0.0, $0.1] }, [[3, 12], [17, 26]])

        XCTAssertEqual(CohereV2WordAligner.normalizeText("Straße 12.3!"), "strasse 12.3")
        XCTAssertEqual(CohereV2WordAligner.normalizePiece("▁CIAO!"), "▁ciao")
    }

    func testMeetingAssemblerAttributesWordsToSpeakersAndInterleavesMic() {
        let sysSegs = [
            SpeakerSegment(start: 0.0, end: 4.0, speaker: "Parlante 1"),
            SpeakerSegment(start: 4.0, end: 5.5, speaker: "Parlante 2"),
            SpeakerSegment(start: 8.5, end: 12.0, speaker: "Parlante 1"),
        ]
        // Un'unica finestra su recording.wav contiene sia Parlante 1 sia Parlante 2, con pausa dove parla "Io" sul mic
        let sysWords = [
            CohereV2TimedWord(word: "Buongiorno", start: 0.6, end: 1.3),
            CohereV2TimedWord(word: "a", start: 1.35, end: 1.5),
            CohereV2TimedWord(word: "tutti.", start: 1.55, end: 2.1),
            CohereV2TimedWord(word: "Sì,", start: 4.1, end: 4.5),
            CohereV2TimedWord(word: "ci", start: 4.55, end: 4.8),
            CohereV2TimedWord(word: "sono.", start: 4.85, end: 5.3),
            CohereV2TimedWord(word: "Iniziamo", start: 8.8, end: 9.5),
            CohereV2TimedWord(word: "ora.", start: 9.6, end: 10.1),
        ]
        let micWords = [
            CohereV2TimedWord(word: "Perfetto,", start: 6.2, end: 6.8),
            CohereV2TimedWord(word: "grazie!", start: 6.85, end: 7.4),
        ]
        let sysAttr = MeetingAssembler.attributeWords(sysWords, clipStart: 0.0, segments: sysSegs, fallbackSpeaker: "Parlante 1")
        let micAttr = MeetingAssembler.attributeWords(
            micWords, clipStart: 0.0,
            segments: [SpeakerSegment(start: 6.0, end: 7.5, speaker: "Gabriele")],
            fallbackSpeaker: "Gabriele")

        let turns = MeetingAssembler.mergeChronologically(
            MeetingAssembler.subTurns(from: sysAttr) + MeetingAssembler.subTurns(from: micAttr))
        XCTAssertEqual(turns.count, 4)
        XCTAssertEqual(turns[0].speaker, "Parlante 1")
        XCTAssertEqual(turns[0].text, "Buongiorno a tutti.")
        XCTAssertEqual(turns[0].start, 0.6, accuracy: 0.01)

        XCTAssertEqual(turns[1].speaker, "Parlante 2")
        XCTAssertEqual(turns[1].text, "Sì, ci sono.")
        XCTAssertEqual(turns[1].start, 4.1, accuracy: 0.01)

        XCTAssertEqual(turns[2].speaker, "Gabriele")
        XCTAssertEqual(turns[2].text, "Perfetto, grazie!")
        XCTAssertEqual(turns[2].start, 6.2, accuracy: 0.01)

        XCTAssertEqual(turns[3].speaker, "Parlante 1")
        XCTAssertEqual(turns[3].text, "Iniziamo ora.")
        XCTAssertEqual(turns[3].start, 8.8, accuracy: 0.01)

        let md = MeetingAssembler.formatMarkdown(turns)
        XCTAssertTrue(md.contains("**[00:00] Parlante 1:** Buongiorno a tutti."))
        XCTAssertTrue(md.contains("**[00:04] Parlante 2:** Sì, ci sono."))
        XCTAssertTrue(md.contains("**[00:06] Gabriele:** Perfetto, grazie!"))
        XCTAssertTrue(md.contains("**[00:08] Parlante 1:** Iniziamo ora."))
    }

    func testDominantLanguageAndOverlapAwareTurnMerging() {
        let detected = MeetingAssembler.detectDominantLanguage(from: [
            "No, in realtà puoi tranquillamente sganciarti, probabilmente è meglio che rimandiamo."
        ])
        XCTAssertEqual(detected, "it")

        // Se Gabriele fa un breve cenno a 13.5s mentre Parlante 1 parla da 12.8s a 20.8s,
        // la risposta di Gabriele a 21.1s non deve essere fusa col cenno a 13.5s.
        let rawTurns = [
            AssembledTurn(start: 12.8, end: 20.8, speaker: "Parlante 1", text: "Intanto sto cercando di installarti il coso."),
            AssembledTurn(start: 13.5, end: 13.9, speaker: "Gabriele", text: "Va bene?"),
            AssembledTurn(start: 21.1, end: 26.0, speaker: "Gabriele", text: "Va tranquillo, serve per le cinque."),
        ]
        let merged = MeetingAssembler.mergeChronologically(rawTurns)
        XCTAssertEqual(merged.count, 3)
        XCTAssertEqual(merged[1].start, 13.5, accuracy: 0.01)
        XCTAssertEqual(merged[2].start, 21.1, accuracy: 0.01)
    }
}
