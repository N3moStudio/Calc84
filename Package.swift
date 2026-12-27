// swift-tools-version: 6.0

import PackageDescription
import Foundation

let nativeRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
let mathPath = nativeRoot.appendingPathComponent(".build/math").path
let megaHeaders = nativeRoot.appendingPathComponent("Vendor/MEGADependencies/Headers").path
let megaLibraries = nativeRoot.appendingPathComponent("Vendor/MEGADependencies").path
let sdkSources = nativeRoot.appendingPathComponent("Vendor/MEGASDK").path
// The MEGA native library is iOS-only; Linux core tests don't compile it.
let coreOnly = ProcessInfo.processInfo.environment["CALC84_CORE_ONLY"] == "1"

#if os(Linux)
// Apple platforms use the system CryptoKit/CommonCrypto frameworks. Keeping
// swift-crypto in their package graph makes xtool seek unbuilt resource bundles.
let cryptoPackages: [Package.Dependency] = [
    .package(url: "https://github.com/apple/swift-crypto.git", exact: "4.3.1")
]
let cryptoTargets: [Target.Dependency] = [
    .product(name: "Crypto", package: "swift-crypto", condition: .when(platforms: [.linux])),
    .product(name: "CryptoExtras", package: "swift-crypto", condition: .when(platforms: [.linux]))
]
let defaultIOSSDKVersion: String? = "27.1"
#else
let cryptoPackages: [Package.Dependency] = []
let cryptoTargets: [Target.Dependency] = []
let defaultIOSSDKVersion: String? = nil
#endif

// SwiftPM/xtool can stamp fallback SDK metadata even with Xcode's iOS SDK.
// The verifier supplies the actual selected SDK version on macOS. Linux uses
// the installed Darwin SDK version above unless the verifier specifies it.
let iosSDKVersion = ProcessInfo.processInfo.environment["CALC84_IOS_SDK_VERSION"] ?? defaultIOSSDKVersion
let iosLinkerSettings: [LinkerSetting] = iosSDKVersion.map { sdk in
    precondition(sdk.range(of: #"^\d+\.\d+(\.\d+)?$"#, options: .regularExpression) != nil,
                 "Invalid CALC84_IOS_SDK_VERSION")
    return [.unsafeFlags([
        "-Xlinker", "-platform_version", "-Xlinker", "ios",
        "-Xlinker", "17.0", "-Xlinker", sdk
    ], .when(platforms: [.iOS]))]
} ?? []

let package = Package(
    name: "Calc84",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
    ],
    products: [
        // An xtool project should contain exactly one library product,
        // representing the main app.
        .library(
            name: "Calc84",
            targets: ["Calc84"]
        ),
    ],
    dependencies: cryptoPackages,
    targets: [
        .target(
            name: "Calc84", dependencies: coreOnly ? ["CalcCore"] : ["CalcCore", .target(name: "CalcMega", condition: .when(platforms: [.iOS]))],
            exclude: ["Info.plist"], resources: [.copy("Resources"), .copy("PrivacyInfo.xcprivacy")],
            linkerSettings: iosLinkerSettings
        ),
        .target(name: "MEGACore", path: "Vendor/MEGASDK", exclude: [
            "bindings", "cmake", "contrib", "examples", "tests", "tools",
            "src/android", "src/common/client_adapter_with_sync.cpp", "src/common/platform/windows",
            "src/fuse/supported", "src/win32", "src/file_service/documentation", "third_party/utf8proc/utf8proc_data.c"
        // Debug simulator linking retains SDK helpers that Release can strip.
        // Compile their real implementations in both builds.
        ], sources: ["src", "third_party/utf8proc/utf8proc.cpp", "third_party/ccronexpr/ccronexpr.cpp",
                     "third_party/http_parser/http_parser.cpp", "third_party/zxcvbn-c/zxcvbn.cpp"], publicHeadersPath: "include",
        cSettings: [.unsafeFlags(["-I" + megaHeaders])],
        cxxSettings: [.headerSearchPath("bindings/ios"), .headerSearchPath("include/mega/osx"),
            .headerSearchPath("include/mega/posix"), .headerSearchPath("src/common/platform/posix"),
            .headerSearchPath("src/file_service"), .headerSearchPath("src/fuse/unsupported"),
            .headerSearchPath("third_party"), .define("HAVE_LIBUV"), .define("ENABLE_CHAT"), .define("NDEBUG", .when(configuration: .release)),
            .unsafeFlags(["-I" + megaHeaders])],
        linkerSettings: [.unsafeFlags(["-L" + megaLibraries, "-lmega"]), .linkedLibrary("c++"),
            .linkedLibrary("z"), .linkedLibrary("sqlite3"), .linkedLibrary("resolv"), .linkedLibrary("icucore"),
            .linkedFramework("QuickLookThumbnailing"), .linkedFramework("AVFoundation"),
            .linkedFramework("CFNetwork"), .linkedFramework("Security"), .linkedFramework("CoreGraphics"),
            .linkedFramework("ImageIO"), .linkedFramework("UIKit"), .linkedFramework("UniformTypeIdentifiers")]),
        .target(name: "CalcMega", dependencies: ["MEGACore"], publicHeadersPath: "include",
            cxxSettings: [.unsafeFlags(["-I" + sdkSources + "/include", "-I" + sdkSources + "/bindings/ios", "-I" + megaHeaders])]),
        .systemLibrary(name: "CalcMath"),
        .target(name: "CalcCore", dependencies: cryptoTargets + ["CalcMath"],
            linkerSettings: [
                .unsafeFlags(["-L" + mathPath + "/host"], .when(platforms: [.macOS, .linux])),
                .unsafeFlags(["-L" + mathPath + "/ios"], .when(platforms: [.iOS]))
            ]),
        .testTarget(name: "CalcCoreTests", dependencies: ["CalcCore"])
    ].filter { !coreOnly || !["MEGACore", "CalcMega"].contains($0.name) },
    swiftLanguageModes: [.v5],
    cxxLanguageStandard: .cxx17
)
