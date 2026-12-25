// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TransKey",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .library(
            name: "TransKeyCore",
            targets: ["TransKeyCore"]
        )
    ],
    targets: [
        .target(
            name: "TransKeyCore",
            path: "Sources/TransKeyCore",
            resources: [
                .copy("Resources/pinyin_lexicon.tsv")
            ]
        ),
        .testTarget(
            name: "TransKeyCoreTests",
            dependencies: ["TransKeyCore"],
            path: "Tests/TransKeyCoreTests"
        )
    ]
)
