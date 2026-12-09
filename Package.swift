// swift-tools-version: 6.0
import PackageDescription

// Camadas (dependência só para baixo), conforme o Figma, página 08:
//   App/ (projeto Xcode, @main) → AppUI → Annotate · Studio · Recognize · Library
//   Studio → Recording → Capture   ·   AppUI → DesignSystem
// Fase 0: Capture (área + rolagem), Recording (SCStream → AVAssetWriter) e Studio
// (zoom automático, export GIF). Phase0/ é um pacote à parte com a CLI e o app Lab.
// Onda 1: DesignSystem (tokens do Figma) e AppUI (barra de menu, atalhos, ajustes, boas-vindas).
// macOS mínimo ainda em aberto (PLANO, decisão 1); .v15 é o piso que as APIs usadas exigem.
let package = Package(
    name: "shotport",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "AppUI", targets: ["AppUI"]),
        .library(name: "Capture", targets: ["Capture"]),
        .library(name: "Recording", targets: ["Recording"]),
        .library(name: "Studio", targets: ["Studio"]),
    ],
    dependencies: [
        // Atalhos globais configuráveis com gravador de atalho (Figma, página 08).
        .package(url: "https://github.com/sindresorhus/KeyboardShortcuts", from: "2.0.0"),
    ],
    targets: [
        // Captura de área/tela com ScreenCaptureKit, geometria multi-monitor e captura com rolagem
        // (Scrolling/ adaptado do Capso, MIT — ver THIRD_PARTY.md).
        .target(name: "Capture"),
        // Gravação: SCStream (vídeo + áudio do sistema + microfone) → AVAssetWriter.
        .target(name: "Recording"),
        // Pós-produção: zoom automático (mola), render e export GIF/MP4.
        .target(name: "Studio", dependencies: ["Recording", "Annotation"]),
        .target(name: "DesignSystem"),
        // Onda 3: modelo e renderização das anotações (sem AppKit, testável).
        .target(name: "Annotation"),
        .testTarget(name: "AnnotationTests", dependencies: ["Annotation"]),
        .testTarget(name: "RecordingTests", dependencies: ["Recording"]),
        .target(name: "AppUI", dependencies: ["DesignSystem", "Capture", "Annotation", "Recording", "Studio",
                                              .product(name: "KeyboardShortcuts", package: "KeyboardShortcuts")]),
        // Ferramenta de desenvolvimento: renderiza telas em PNG (claro/escuro) para comparar com o Figma.
        // O Info.plist embutido declara pt-BR (senão o KeyboardShortcuts e o Finder respondem em inglês).
        .executableTarget(name: "Snapshots", dependencies: ["AppUI"],
                          linkerSettings: [.unsafeFlags(["-Xlinker", "-sectcreate", "-Xlinker", "__TEXT", "-Xlinker", "__info_plist", "-Xlinker", "Sources/Snapshots/Info.plist"])]),
        .testTarget(name: "AppUITests", dependencies: ["AppUI"]),
        .testTarget(name: "CaptureTests", dependencies: ["Capture"]),
        .testTarget(name: "StudioTests", dependencies: ["Studio"]),
    ]
)
