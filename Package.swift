// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Calendar",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "CalendarCore", targets: ["CalendarCore"]),
        .library(name: "CalendarStorage", targets: ["CalendarStorage"]),
        .library(name: "CalendarSync", targets: ["CalendarSync"]),
        .library(name: "CalendarUI", targets: ["CalendarUI"])
    ],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift.git", from: "7.0.0")
    ],
    targets: [
        .target(
            name: "CalendarCore"
        ),
        .target(
            name: "CalendarStorage",
            dependencies: [
                "CalendarCore",
                .product(name: "GRDB", package: "GRDB.swift")
            ]
        ),
        .target(
            name: "CalendarSync",
            dependencies: [
                "CalendarCore",
                "CalendarStorage"
            ]
        ),
        .target(
            name: "CalendarUI",
            dependencies: [
                "CalendarCore",
                "CalendarStorage"
            ]
        ),
        .testTarget(
            name: "CalendarCoreTests",
            dependencies: ["CalendarCore"]
        ),
        .testTarget(
            name: "CalendarStorageTests",
            dependencies: [
                "CalendarStorage",
                "CalendarCore"
            ]
        ),
        .testTarget(
            name: "CalendarSyncTests",
            dependencies: [
                "CalendarSync",
                "CalendarCore",
                "CalendarStorage"
            ]
        )
    ]
)
