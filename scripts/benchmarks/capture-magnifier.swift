import AppKit
import MacToolsPluginKit

@testable import ScreenshotPlugin

@main
@MainActor
struct CaptureMagnifierBenchmark {
    static func main() {
        let width = 2_560
        let height = 1_440
        let image = makeImage(width: width, height: height)
        let magnifier: CaptureMagnifierView
        #if LEGACY_CAPTURE_MAGNIFIER
        let preferences = UserDefaults(suiteName: "MacTools.MagnifierBenchmark.\(UUID())")!
        let environment = ScreenshotEnvironment(storage: UserDefaultsPluginStorage(pluginID: "benchmark", userDefaults: preferences),
                                                localization: PluginLocalization(bundle: .main))
        magnifier = CaptureMagnifierView(environment: environment)
        #else
        magnifier = CaptureMagnifierView(showsColorControls: true) { .init(position: "", rgb: "") }
        #endif
        magnifier.prepare(image: image, size: NSSize(width: width, height: height))
        let fixed = CGPoint(x: 600.5, y: 600.5)
        report("Repeated pixel", count: 50_000, magnifier: magnifier) { _ in fixed }
        report("Moving pointer", count: 50_000, magnifier: magnifier) {
            CGPoint(x: CGFloat($0 % width) + 0.5, y: CGFloat($0 % height) + 0.5)
        }
        let boundary = magnifier.color(at: CGPoint(x: 0, y: height - 1))
        print("Top row at an exact point boundary: \(boundary?.red ?? -1)")
    }

    private static func makeImage(width: Int, height: Int) -> CGImage {
        var bytes = Data(repeating: 255, count: width * height * 4)
        bytes.withUnsafeMutableBytes { buffer in
            for row in 0..<height {
                for column in 0..<width {
                    buffer[(row * width + column) * 4] = UInt8((row + column) % 255)
                }
            }
        }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: CGDataProvider(data: bytes as CFData)!, decode: nil,
                       shouldInterpolate: false, intent: .defaultIntent)!
    }

    private static func report(
        _ workload: String, count: Int, magnifier: CaptureMagnifierView, point: (Int) -> NSPoint
    ) {
        var total = 0
        let start = DispatchTime.now().uptimeNanoseconds
        for index in 0..<count {
            total += magnifier.color(at: point(index))!.red
        }
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
        print(String(format: "%@: %.3f ms, checksum %d", workload, elapsed, total))
    }
}
