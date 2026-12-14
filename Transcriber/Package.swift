// swift-tools-version: 5.10
// meeting-transcriber: transcript locale di una cartella di Overheard (Cohere Transcribe 2 / Nano + diarizzazione).
// Build: ./build.sh (compila anche mlx.metallib, necessario a runtime accanto all'eseguibile)
import PackageDescription

let package = Package(
    name: "meeting-transcriber",
    platforms: [.macOS("15.0")],
    dependencies: [
        .package(url: "https://github.com/soniqo/speech-swift", exact: "0.0.28"),
        .package(url: "https://github.com/ml-explore/mlx-swift", exact: "0.31.6"),
        .package(url: "https://github.com/huggingface/swift-transformers", exact: "1.3.5"),
    ],
    targets: [
        .target(
            name: "CohereTranscribe2",
            dependencies: [
                .product(name: "CohereTranscribeASR", package: "speech-swift"),
                .product(name: "AudioCommon", package: "speech-swift"),
                .product(name: "MLX", package: "mlx-swift"),
                .product(name: "MLXNN", package: "mlx-swift"),
                .product(name: "MLXFast", package: "mlx-swift"),
                .product(name: "Tokenizers", package: "swift-transformers"),
            ]
        ),
        .executableTarget(
            name: "meeting-transcriber",
            dependencies: [
                "CohereTranscribe2",
                .product(name: "CohereTranscribeASR", package: "speech-swift"),
                .product(name: "SpeechVAD", package: "speech-swift"),
                .product(name: "AudioCommon", package: "speech-swift"),
            ]
        ),
        .testTarget(
            name: "CohereTranscribe2Tests",
            dependencies: [
                "CohereTranscribe2",
                .product(name: "AudioCommon", package: "speech-swift"),
            ]
        ),
    ]
)
