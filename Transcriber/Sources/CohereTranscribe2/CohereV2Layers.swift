import MLX
import MLXFast
import MLXNN

final class CohereV2FeedForward: Module {
    @ModuleInfo(key: "gate_proj") var gate: Linear
    @ModuleInfo(key: "up_proj") var up: Linear
    @ModuleInfo(key: "down_proj") var down: Linear

    init(width: Int, intermediate: Int, bias: Bool) {
        _gate.wrappedValue = Linear(width, intermediate, bias: bias)
        _up.wrappedValue = Linear(width, intermediate, bias: bias)
        _down.wrappedValue = Linear(intermediate, width, bias: bias)
    }

    func callAsFunction(_ input: MLXArray) -> MLXArray {
        down(silu(gate(input)) * up(input))
    }
}

struct CohereV2KeyValues {
    let keys: MLXArray
    let values: MLXArray

    var length: Int { keys.dim(2) }

    func appending(_ other: Self) -> Self {
        Self(
            keys: concatenated([keys, other.keys], axis: 2),
            values: concatenated([values, other.values], axis: 2))
    }
}

final class CohereV2Attention: Module {
    @ModuleInfo(key: "q_proj") var query: Linear
    @ModuleInfo(key: "k_proj") var key: Linear
    @ModuleInfo(key: "v_proj") var value: Linear
    @ModuleInfo(key: "o_proj") var output: Linear
    @ModuleInfo(key: "q_norm") var queryNorm: RMSNorm
    @ModuleInfo(key: "k_norm") var keyNorm: RMSNorm

    private let heads: Int
    private let kvHeads: Int
    private let headDim: Int
    private let scale: Float
    private let rotary: RoPE?

    init(
        width: Int, heads: Int, kvHeads: Int, headDim: Int,
        epsilon: Float, rotaryBase: Float?, bias: Bool, outputBias: Bool
    ) {
        self.heads = heads
        self.kvHeads = kvHeads
        self.headDim = headDim
        scale = 1 / Float(headDim).squareRoot()
        rotary = rotaryBase.map { RoPE(dimensions: headDim, traditional: false, base: $0) }
        _query.wrappedValue = Linear(width, heads * headDim, bias: bias)
        _key.wrappedValue = Linear(width, kvHeads * headDim, bias: bias)
        _value.wrappedValue = Linear(width, kvHeads * headDim, bias: bias)
        _output.wrappedValue = Linear(heads * headDim, width, bias: outputBias)
        _queryNorm.wrappedValue = RMSNorm(dimensions: headDim, eps: epsilon)
        _keyNorm.wrappedValue = RMSNorm(dimensions: headDim, eps: epsilon)
    }

    func keyValues(_ source: MLXArray, offset: Int = 0) -> CohereV2KeyValues {
        let batch = source.dim(0)
        let length = source.dim(1)
        let k = keyNorm(key(source).reshaped(batch, length, kvHeads, headDim))
            .transposed(0, 2, 1, 3)
        let v = value(source).reshaped(batch, length, kvHeads, headDim)
            .transposed(0, 2, 1, 3)
        return CohereV2KeyValues(keys: rotary?(k, offset: offset) ?? k, values: v)
    }

    func callAsFunction(
        _ input: MLXArray, keyValues: CohereV2KeyValues, offset: Int = 0, causal: Bool = false
    ) -> MLXArray {
        let batch = input.dim(0)
        let length = input.dim(1)
        let q = queryNorm(query(input).reshaped(batch, length, heads, headDim))
            .transposed(0, 2, 1, 3)
        let attended = MLXFast.scaledDotProductAttention(
            queries: rotary?(q, offset: offset) ?? q,
            keys: keyValues.keys, values: keyValues.values,
            scale: scale, mask: causal ? .causal : .none)
        return output(attended.transposed(0, 2, 1, 3).reshaped(batch, length, heads * headDim))
    }
}

final class CohereV2Subsampler: Module {
    let conv0: Conv2d
    let conv2: Conv2d
    let conv3: Conv2d
    let conv5: Conv2d
    let conv6: Conv2d
    @ModuleInfo(key: "linear") var projection: Linear

    init(_ config: CohereV2EncoderConfig) {
        let channels = config.subsamplingConvChannels
        let kernel = config.subsamplingConvKernelSize
        let stride = config.subsamplingConvStride
        conv0 = Conv2d(inputChannels: 1, outputChannels: channels, kernelSize: .init(kernel),
                       stride: .init(stride), padding: .init(kernel / 2))
        conv2 = Conv2d(inputChannels: channels, outputChannels: channels, kernelSize: .init(kernel),
                       stride: .init(stride), padding: .init(kernel / 2), groups: channels)
        conv3 = Conv2d(inputChannels: channels, outputChannels: channels, kernelSize: 1)
        conv5 = Conv2d(inputChannels: channels, outputChannels: channels, kernelSize: .init(kernel),
                       stride: .init(stride), padding: .init(kernel / 2), groups: channels)
        conv6 = Conv2d(inputChannels: channels, outputChannels: channels, kernelSize: 1)
        _projection.wrappedValue = Linear(
            channels * (config.numMelBins / config.subsamplingFactor), config.hiddenSize)
    }

    var inputDType: DType { conv0.weight.dtype }

    /// `features` ha forma `[B, T, mels]`.
    func callAsFunction(_ features: MLXArray) -> MLXArray {
        var frames = silu(conv0(features.expandedDimensions(axis: -1)))
        frames = silu(conv3(conv2(frames)))
        frames = silu(conv6(conv5(frames)))
        return projection(frames.transposed(0, 1, 3, 2).reshaped(frames.dim(0), frames.dim(1), -1))
    }
}

final class CohereV2Convolution: Module {
    @ModuleInfo(key: "pointwise_conv1") var gate: Conv1d
    @ModuleInfo(key: "depthwise_conv") var depthwise: Conv1d
    @ModuleInfo(key: "pointwise_conv2") var output: Conv1d
    let norm: BatchNorm

    init(_ config: CohereV2EncoderConfig) {
        let width = config.hiddenSize
        let kernel = config.convKernelSize
        let bias = config.convolutionBias
        _gate.wrappedValue = Conv1d(inputChannels: width, outputChannels: 2 * width, kernelSize: 1, bias: bias)
        _depthwise.wrappedValue = Conv1d(
            inputChannels: width, outputChannels: width, kernelSize: kernel,
            padding: kernel / 2, groups: width, bias: bias)
        _output.wrappedValue = Conv1d(inputChannels: width, outputChannels: width, kernelSize: 1, bias: bias)
        norm = BatchNorm(featureCount: width, eps: 1e-5)
    }

    func callAsFunction(_ input: MLXArray) -> MLXArray {
        let gated = gate(input).split(parts: 2, axis: -1)
        return output(silu(norm(depthwise(gated[0] * sigmoid(gated[1])))))
    }
}

final class CohereV2EncoderLayer: Module {
    @ModuleInfo(key: "norm_feed_forward1") var firstNorm: RMSNorm
    @ModuleInfo(key: "feed_forward1") var firstFFN: CohereV2FeedForward
    @ModuleInfo(key: "norm_self_att") var attentionNorm: RMSNorm
    @ModuleInfo(key: "self_attn") var attention: CohereV2Attention
    @ModuleInfo(key: "norm_conv") var convolutionNorm: RMSNorm
    @ModuleInfo(key: "conv") var convolution: CohereV2Convolution
    @ModuleInfo(key: "norm_feed_forward2") var secondNorm: RMSNorm
    @ModuleInfo(key: "feed_forward2") var secondFFN: CohereV2FeedForward
    private let residualScale: Float

    init(_ config: CohereV2EncoderConfig) {
        let width = config.hiddenSize
        let heads = config.numAttentionHeads
        let eps = config.rmsNormEps
        residualScale = config.feedForwardResidualScale
        _firstNorm.wrappedValue = RMSNorm(dimensions: width, eps: eps)
        _firstFFN.wrappedValue = CohereV2FeedForward(
            width: width, intermediate: config.intermediateSize, bias: config.mlpBias)
        _attentionNorm.wrappedValue = RMSNorm(dimensions: width, eps: eps)
        _attention.wrappedValue = CohereV2Attention(
            width: width, heads: heads, kvHeads: heads, headDim: config.headDim,
            epsilon: eps, rotaryBase: config.ropeTheta,
            bias: config.attentionBias, outputBias: config.attentionOutputBias)
        _convolutionNorm.wrappedValue = RMSNorm(dimensions: width, eps: eps)
        _convolution.wrappedValue = CohereV2Convolution(config)
        _secondNorm.wrappedValue = RMSNorm(dimensions: width, eps: eps)
        _secondFFN.wrappedValue = CohereV2FeedForward(
            width: width, intermediate: config.intermediateSize, bias: config.mlpBias)
    }

    func callAsFunction(_ input: MLXArray) -> MLXArray {
        let first = input + residualScale * firstFFN(firstNorm(input))
        let normalized = attentionNorm(first)
        let attended = first + attention(normalized, keyValues: attention.keyValues(normalized))
        let convolved = attended + convolution(convolutionNorm(attended))
        return convolved + residualScale * secondFFN(secondNorm(convolved))
    }
}

final class CohereV2Encoder: Module {
    let subsampler: CohereV2Subsampler
    let layers: [CohereV2EncoderLayer]
    @ModuleInfo(key: "out_norm") var outputNorm: RMSNorm

    init(_ config: CohereV2EncoderConfig) {
        subsampler = CohereV2Subsampler(config)
        layers = (0..<config.numHiddenLayers).map { _ in CohereV2EncoderLayer(config) }
        _outputNorm.wrappedValue = RMSNorm(dimensions: config.hiddenSize, eps: config.rmsNormEps)
    }

    /// `features` ha forma `[B, T, mels]`; ritorna `(encoded, capturedStates)`.
    func encode(_ features: MLXArray, capture: Set<Int> = []) -> (MLXArray, [Int: MLXArray]) {
        var states = subsampler(features.asType(subsampler.inputDType))
        var captured: [Int: MLXArray] = [:]
        for (index, layer) in layers.enumerated() {
            states = layer(states)
            if capture.contains(index) { captured[index] = states }
            eval(states)
        }
        return (outputNorm(states), captured)
    }
}

struct CohereV2DecoderCache {
    var tokens: CohereV2KeyValues?
    let audio: CohereV2KeyValues
}

final class CohereV2DecoderLayer: Module {
    @ModuleInfo(key: "input_layernorm") var selfNorm: RMSNorm
    @ModuleInfo(key: "self_attn") var selfAttention: CohereV2Attention
    @ModuleInfo(key: "post_attention_layernorm") var crossNorm: RMSNorm
    @ModuleInfo(key: "encoder_attn") var crossAttention: CohereV2Attention
    @ModuleInfo(key: "final_layernorm") var ffnNorm: RMSNorm
    @ModuleInfo(key: "mlp") var feedForward: CohereV2FeedForward

    init(_ config: CohereV2DecoderConfig) {
        let width = config.hiddenSize
        let heads = config.numAttentionHeads
        let eps = config.rmsNormEps
        _selfNorm.wrappedValue = RMSNorm(dimensions: width, eps: eps)
        _selfAttention.wrappedValue = CohereV2Attention(
            width: width, heads: heads, kvHeads: config.numKeyValueHeads, headDim: config.headDim,
            epsilon: eps, rotaryBase: config.ropeTheta,
            bias: config.attentionBias, outputBias: config.attentionBias)
        _crossNorm.wrappedValue = RMSNorm(dimensions: width, eps: eps)
        _crossAttention.wrappedValue = CohereV2Attention(
            width: width, heads: heads, kvHeads: heads, headDim: config.headDim,
            epsilon: eps, rotaryBase: nil, bias: config.attentionBias, outputBias: config.attentionBias)
        _ffnNorm.wrappedValue = RMSNorm(dimensions: width, eps: eps)
        _feedForward.wrappedValue = CohereV2FeedForward(
            width: width, intermediate: config.intermediateSize, bias: config.mlpBias)
    }

    func callAsFunction(_ input: MLXArray, cache: inout CohereV2DecoderCache) -> MLXArray {
        let normalized = selfNorm(input)
        let offset = cache.tokens?.length ?? 0
        let current = selfAttention.keyValues(normalized, offset: offset)
        let combined = cache.tokens?.appending(current) ?? current
        cache.tokens = combined
        let attended = input + selfAttention(
            normalized, keyValues: combined, offset: offset, causal: input.dim(1) > 1)
        let cross = attended + crossAttention(crossNorm(attended), keyValues: cache.audio)
        return cross + feedForward(ffnNorm(cross))
    }
}

final class CohereV2Decoder: Module {
    @ModuleInfo(key: "embed_tokens") var embedding: Embedding
    let layers: [CohereV2DecoderLayer]
    let norm: RMSNorm
    @ModuleInfo(key: "proj") var bridge: Linear

    init(_ config: CohereV2DecoderConfig) {
        norm = RMSNorm(dimensions: config.hiddenSize, eps: config.rmsNormEps)
        _embedding.wrappedValue = Embedding(
            embeddingCount: config.vocabSize, dimensions: config.hiddenSize)
        layers = (0..<config.numHiddenLayers).map { _ in CohereV2DecoderLayer(config) }
        _bridge.wrappedValue = Linear(config.encoderHiddenSize, config.hiddenSize, bias: false)
    }

    func makeCache(encoderStates: MLXArray) -> [CohereV2DecoderCache] {
        let audio = bridge(encoderStates)
        return layers.map { CohereV2DecoderCache(audio: $0.crossAttention.keyValues(audio)) }
    }

    func nextToken(_ ids: MLXArray, projOut: Linear?, cache: inout [CohereV2DecoderCache]) -> Int {
        var x = embedding(ids)
        for index in layers.indices {
            x = layers[index](x, cache: &cache[index])
        }
        let hidden = norm(x)
        let logits = projOut.map { $0(hidden) } ?? embedding.asLinear(hidden)
        return logits[0, -1].asType(.float32).argMax(axis: -1).item(Int.self)
    }
}

final class CohereV2Backbone: Module {
    let encoder: CohereV2Encoder
    let decoder: CohereV2Decoder

    init(_ config: CohereV2Config) {
        encoder = CohereV2Encoder(config.encoderConfig)
        decoder = CohereV2Decoder(config.decoderConfig)
    }
}
