// swift-tools-version: 6.0
import PackageDescription

// Provas da Fase 0 que não precisam de permissão (rodam na CLI). As que precisam de
// Gravação de Tela ficam no app Lab (Lab/), assinado com o certificado local.
let package = Package(
    name: "ShotportPhase0",
    platforms: [.macOS(.v15)],
    dependencies: [.package(path: "..")],
    targets: [
        .executableTarget(name: "shot", dependencies: [
            .product(name: "Capture", package: "shotport"),
            .product(name: "Studio", package: "shotport"),
        ]),
    ]
)
