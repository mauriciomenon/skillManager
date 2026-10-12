// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SkillManager",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "SkillCore", targets: ["SkillCore"]),
        .executable(name: "SkillManager", targets: ["SkillManagerApp"]),
    ],
    targets: [
        // Toda a logica (sqlite, lock, backup, lint, busca). Sem UI, sem dependencias externas.
        .target(name: "SkillCore", linkerSettings: [.linkedLibrary("sqlite3")]),
        .executableTarget(name: "SkillManagerApp", dependencies: ["SkillCore"]),
        // CLI somente leitura (doctor): mesma logica do app, util para verificar a maquina real sem UI.
        .executableTarget(name: "skillctl", dependencies: ["SkillCore"]),
        .testTarget(name: "SkillCoreTests", dependencies: ["SkillCore"]),
    ]
)
