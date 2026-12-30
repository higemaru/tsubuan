// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Tsubuan",
    platforms: [.macOS("15.6")],
    dependencies: [
        // 1.0 までは破壊的変更がありうるので、動作を確かめたコミットに固定する
        .package(
            url: "https://github.com/azooKey/AzooKeyKanaKanjiConverter",
            revision: "6da817432df43103904332a237a424a1ff015d14",
            traits: ["Zenzai"]
        ),
    ],
    targets: [
        .executableTarget(
            name: "Tsubuan",
            dependencies: [
                .product(name: "KanaKanjiConverterModuleWithDefaultDictionary", package: "AzooKeyKanaKanjiConverter"),
            ],
            path: "src",
            exclude: ["Info.plist"],
            swiftSettings: [.interoperabilityMode(.Cxx), .swiftLanguageMode(.v5)],
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
        ),
    ]
)
