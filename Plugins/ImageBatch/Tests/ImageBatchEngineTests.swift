import Combine
import CoreGraphics
import Foundation
import ImageIO
import MacToolsPluginKit
import PDFKit
import XCTest
@testable import ImageBatchPlugin

final class ImageBatchEngineTests: XCTestCase {
    private var tempDir: URL!
    private let engine = ImageBatchEngine()

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("ImageBatchEngineTests_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir, FileManager.default.fileExists(atPath: tempDir.path) {
            try? FileManager.default.removeItem(at: tempDir)
        }
        try super.tearDownWithError()
    }

    // MARK: - Helpers

    private func makeTestImageURL(width: Int = 200, height: Int = 100, format: ImageBatchOutputFormat = .png, filename: String? = nil) throws -> URL {
        let name = filename ?? "test_\(UUID().uuidString).\(format.fileExtension)"
        let fileURL = tempDir.appendingPathComponent(name)

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let context = try XCTUnwrap(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))

        context.setFillColor(CGColor(srgbRed: 0.2, green: 0.6, blue: 0.8, alpha: 1.0))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let cgImage = try XCTUnwrap(context.makeImage())

        try engine.write(image: cgImage, to: fileURL, format: format)
        return fileURL
    }

    // MARK: - Tests

    func testInspectImageValidDimensions() throws {
        let url = try makeTestImageURL(width: 320, height: 240)
        let inspection = try engine.inspectImage(at: url)
        XCTAssertEqual(inspection.size.width, 320)
        XCTAssertEqual(inspection.size.height, 240)
        XCTAssertFalse(inspection.isMultiFrame)
    }

    func testResolveDestinationPreservesOriginalAndAvoidsCollision() throws {
        let sourceURL = try makeTestImageURL(width: 100, height: 100, filename: "sample.png")
        let dest1 = engine.resolveDestinationURL(for: sourceURL, in: tempDir, suffix: "_processed", targetExtension: "png")

        XCTAssertNotEqual(sourceURL, dest1)
        XCTAssertEqual(dest1.lastPathComponent, "sample_processed.png")

        // Create the file at dest1 so it collides next time
        try "dummy".write(to: dest1, atomically: true, encoding: .utf8)
        let dest2 = engine.resolveDestinationURL(for: sourceURL, in: tempDir, suffix: "_processed", targetExtension: "png")
        XCTAssertEqual(dest2.lastPathComponent, "sample_processed_1.png")
    }

    func testConvertFormatChangesExtensionAndDecodesSuccessfully() throws {
        let sourceURL = try makeTestImageURL(width: 120, height: 80, format: .png)
        let destURL = tempDir.appendingPathComponent("converted.jpg")

        try engine.convert(sourceURL: sourceURL, destinationURL: destURL, format: .jpeg)
        XCTAssertTrue(FileManager.default.fileExists(atPath: destURL.path))

        let decoded = try engine.loadUprightCGImage(from: destURL)
        XCTAssertEqual(decoded.width, 120)
        XCTAssertEqual(decoded.height, 80)
    }

    func testResizePercentageAndFixedPixelsWithAspectRatio() throws {
        let sourceURL = try makeTestImageURL(width: 200, height: 100)
        let destPercent = tempDir.appendingPathComponent("resized_50.png")

        try engine.resize(
            sourceURL: sourceURL,
            destinationURL: destPercent,
            mode: .percentage,
            targetWidth: 0,
            targetHeight: 0,
            percentage: 50,
            preserveAspect: true,
            outputFormat: .png
        )

        let decodedPercent = try engine.loadUprightCGImage(from: destPercent)
        XCTAssertEqual(decodedPercent.width, 100)
        XCTAssertEqual(decodedPercent.height, 50)

        let destFixed = tempDir.appendingPathComponent("resized_fixed.png")
        try engine.resize(
            sourceURL: sourceURL,
            destinationURL: destFixed,
            mode: .fixedPixels,
            targetWidth: 300,
            targetHeight: 300,
            percentage: 100,
            preserveAspect: true,
            outputFormat: .png
        )

        let decodedFixed = try engine.loadUprightCGImage(from: destFixed)
        // With 2:1 aspect ratio fitting in 300x300, width is 300 and height is 150
        XCTAssertEqual(decodedFixed.width, 300)
        XCTAssertEqual(decodedFixed.height, 150)
    }

    func testRotate90DegreesSwapsDimensions() throws {
        let sourceURL = try makeTestImageURL(width: 200, height: 100)
        let destURL = tempDir.appendingPathComponent("rotated_90.png")

        try engine.rotate(sourceURL: sourceURL, destinationURL: destURL, degrees: 90, outputFormat: .png)
        let decoded = try engine.loadUprightCGImage(from: destURL)

        XCTAssertEqual(decoded.width, 100)
        XCTAssertEqual(decoded.height, 200)
    }

    func testCenteredCropRatioMatchesExpectedAspect() throws {
        let sourceURL = try makeTestImageURL(width: 200, height: 100) // 2:1
        let destURL = tempDir.appendingPathComponent("cropped_1x1.png")

        try engine.crop(sourceURL: sourceURL, destinationURL: destURL, ratio: .ratio1x1, customWidth: 1, customHeight: 1, outputFormat: .png)
        let decoded = try engine.loadUprightCGImage(from: destURL)

        XCTAssertEqual(decoded.width, 100)
        XCTAssertEqual(decoded.height, 100)
    }

    func testPaddingExpandsImageDimensionsByPaddingValues() throws {
        let sourceURL = try makeTestImageURL(width: 100, height: 100)
        let destURL = tempDir.appendingPathComponent("padded.png")

        var params = ImageBatchParameters()
        params.paddingUniform = true
        params.paddingValue = 20
        params.paddingColorHex = "#FFFFFF"

        try engine.padding(sourceURL: sourceURL, destinationURL: destURL, params: params, outputFormat: .png)
        let decoded = try engine.loadUprightCGImage(from: destURL)

        XCTAssertEqual(decoded.width, 140) // 100 + 20 + 20
        XCTAssertEqual(decoded.height, 140)
    }

    func testRoundedCornersClipsImage() throws {
        let sourceURL = try makeTestImageURL(width: 100, height: 100)
        let destURL = tempDir.appendingPathComponent("rounded.png")

        try engine.roundedCorners(sourceURL: sourceURL, destinationURL: destURL, radiusPercentage: 20, outputFormat: .png)
        let decoded = try engine.loadUprightCGImage(from: destURL)

        XCTAssertEqual(decoded.width, 100)
        XCTAssertEqual(decoded.height, 100)
    }

    func testWatermarkAppliesWithoutCrashing() throws {
        let sourceURL = try makeTestImageURL(width: 200, height: 150)
        let destURL = tempDir.appendingPathComponent("watermarked.png")

        var params = ImageBatchParameters()
        params.watermarkKind = .text
        params.watermarkText = "Test Watermark"
        params.watermarkPosition = .bottomRight

        try engine.watermark(sourceURL: sourceURL, destinationURL: destURL, params: params, outputFormat: .png)
        let decoded = try engine.loadUprightCGImage(from: destURL)

        XCTAssertEqual(decoded.width, 200)
        XCTAssertEqual(decoded.height, 150)
    }

    func testFlipHorizontalPreservesDimensions() throws {
        let sourceURL = try makeTestImageURL(width: 180, height: 120)
        let destURL = tempDir.appendingPathComponent("flipped.png")

        try engine.flip(sourceURL: sourceURL, destinationURL: destURL, direction: .horizontal, outputFormat: .png)
        let decoded = try engine.loadUprightCGImage(from: destURL)

        XCTAssertEqual(decoded.width, 180)
        XCTAssertEqual(decoded.height, 120)
    }

    func testMergeImagesCalculatesCombinedDimensions() throws {
        let url1 = try makeTestImageURL(width: 100, height: 80, filename: "img1.png")
        let url2 = try makeTestImageURL(width: 100, height: 120, filename: "img2.png")
        let destURL = tempDir.appendingPathComponent("merged.png")

        try engine.mergeImages(
            sourceURLs: [url1, url2],
            destinationURL: destURL,
            direction: .vertical,
            spacing: 10,
            backgroundColorHex: "#FFFFFF",
            outputFormat: .png
        )

        let decoded = try engine.loadUprightCGImage(from: destURL)
        XCTAssertEqual(decoded.width, 100)
        XCTAssertEqual(decoded.height, 80 + 120 + 10)
    }

    func testMergePDFCreatesValidMultiPageDocument() throws {
        let url1 = try makeTestImageURL(width: 100, height: 100, filename: "page1.png")
        let url2 = try makeTestImageURL(width: 120, height: 80, filename: "page2.png")
        let destURL = tempDir.appendingPathComponent("document.pdf")

        try engine.mergeToPDF(sourceURLs: [url1, url2], destinationURL: destURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: destURL.path))

        let pdf = try XCTUnwrap(PDFDocument(url: destURL))
        XCTAssertEqual(pdf.pageCount, 2)
        XCTAssertEqual(pdf.page(at: 1)?.bounds(for: .mediaBox).size, CGSize(width: 120, height: 80))
    }

    func testMergeGIFCreatesValidMultiFrameGIF() throws {
        let url1 = try makeTestImageURL(width: 100, height: 100, filename: "frame1.png")
        let url2 = try makeTestImageURL(width: 100, height: 100, filename: "frame2.png")
        let destURL = tempDir.appendingPathComponent("animation.gif")

        try engine.mergeToGIF(sourceURLs: [url1, url2], destinationURL: destURL, frameDelay: 0.1, loopCount: 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: destURL.path))

        let source = try XCTUnwrap(CGImageSourceCreateWithURL(destURL as CFURL, nil))
        XCTAssertEqual(CGImageSourceGetCount(source), 2)
    }

    func testCompressWritesOutputFile() throws {
        let sourceURL = try makeTestImageURL(width: 300, height: 200, format: .jpeg)
        let destURL = tempDir.appendingPathComponent("compressed.jpg")

        try engine.compress(sourceURL: sourceURL, destinationURL: destURL, quality: 40, targetKB: nil)
        XCTAssertTrue(FileManager.default.fileExists(atPath: destURL.path))
        let fileSize = (try? destURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        XCTAssertGreaterThan(fileSize, 0)
    }

    func testTransformUsesEncoderMatchingActualInputFormat() throws {
        for format in [ImageBatchOutputFormat.jpeg, .tiff] {
            let source = try makeTestImageURL(format: format)
            let job = ImageBatchExport(
                operation: .resize, parameters: ImageBatchParameters(), customDirectory: tempDir, suffix: "_resized"
            )
            let output = try job.transform(ImageBatchItem(sourceURL: source), using: engine)

            XCTAssertEqual(output.pathExtension, format.fileExtension)
            XCTAssertEqual(try engine.inspectImage(at: output).format, format)
            XCTAssertEqual(try engine.inspectImage(at: source).size, CGSize(width: 200, height: 100))
        }
    }

    func testTargetCompressionHonorsLimitOrLeavesNoOutput() throws {
        let source = try makeTestImageURL(width: 1000, height: 1000)
        var parameters = ImageBatchParameters()
        parameters.compressTargetKB = 32
        let job = ImageBatchExport(operation: .compress, parameters: parameters, customDirectory: tempDir, suffix: "_small")
        let output = try job.transform(ImageBatchItem(sourceURL: source), using: engine)

        XCTAssertEqual(output.pathExtension, "jpg")
        XCTAssertEqual(try engine.inspectImage(at: output).format, .jpeg)
        XCTAssertLessThanOrEqual(try XCTUnwrap(output.resourceValues(forKeys: [.fileSizeKey]).fileSize), 32 * 1024)

        parameters.compressTargetKB = 1
        let impossible = ImageBatchExport(
            operation: .compress, parameters: parameters, customDirectory: tempDir, suffix: "_impossible"
        )
        XCTAssertThrowsError(try impossible.transform(ImageBatchItem(sourceURL: source), using: engine)) { error in
            guard case ImageBatchEngineError.targetSizeUnreachable(1) = error else {
                return XCTFail("Expected an unreachable target, got \(error)")
            }
        }
        XCTAssertEqual(
            Set(try FileManager.default.contentsOfDirectory(atPath: tempDir.path)),
            [source.lastPathComponent, output.lastPathComponent]
        )
    }

    func testMergeRejectsMultiFrameInputWithoutPublishingPartialPDF() throws {
        let source = try makeTestImageURL()
        let animation = tempDir.appendingPathComponent("animation.gif")
        try engine.mergeToGIF(sourceURLs: [source, source], destinationURL: animation, frameDelay: 0.2, loopCount: 0)
        let job = ImageBatchExport(
            operation: .mergePDF, parameters: ImageBatchParameters(), customDirectory: tempDir, suffix: "_export"
        )

        XCTAssertThrowsError(try job.merge(
            [ImageBatchItem(sourceURL: source), ImageBatchItem(sourceURL: animation)], using: engine
        )) { error in
            guard case ImageBatchEngineError.multiFrameImageRejected(animation) = error else {
                return XCTFail("Expected multi-frame rejection, got \(error)")
            }
        }
        XCTAssertEqual(
            Set(try FileManager.default.contentsOfDirectory(atPath: tempDir.path)),
            [source.lastPathComponent, animation.lastPathComponent]
        )
    }

    func testMergeRejectsOversizedCanvasBeforeExporting() throws {
        let first = try makeTestImageURL()
        let second = try makeTestImageURL()
        let destination = tempDir.appendingPathComponent("oversized.png")
        XCTAssertThrowsError(try engine.mergeImages(
            sourceURLs: [first, second], destinationURL: destination, direction: .vertical,
            spacing: 1_000_000, backgroundColorHex: "#FFFFFF", outputFormat: .png
        )) { error in
            guard case ImageBatchEngineError.imageTooLarge = error else {
                return XCTFail("Expected the pixel limit, got \(error)")
            }
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
    }

    @MainActor
    func testFolderImportHandlesTemporaryPathAliasesAndSkipsPreviousExports() async throws {
        let folder = URL(fileURLWithPath: "/tmp", isDirectory: true).appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = try makeTestImageURL()
        let input = folder.appendingPathComponent("input.png")
        try FileManager.default.copyItem(at: source, to: input)
        let outputFolder = folder.appendingPathComponent("已处理")
        try FileManager.default.createDirectory(at: outputFolder, withIntermediateDirectories: false)
        try FileManager.default.copyItem(at: source, to: outputFolder.appendingPathComponent("previous.png"))
        let session = ImageBatchSession(storage: UserDefaultsPluginStorage(pluginID: UUID().uuidString))
        let imported = expectation(description: "Folder import finishes")
        session.addFiles([folder, input])
        let observer = session.$isImporting.filter { !$0 }.sink { _ in imported.fulfill() }
        await fulfillment(of: [imported], timeout: 5)
        observer.cancel()

        XCTAssertEqual(session.items.map(\.sourceURL), [input])
    }

    func testSymbolicLinkRejection() throws {
        let sourceURL = try makeTestImageURL(width: 100, height: 100)
        let symlinkURL = tempDir.appendingPathComponent("symlink.png")
        try FileManager.default.createSymbolicLink(at: symlinkURL, withDestinationURL: sourceURL)

        XCTAssertThrowsError(try engine.inspectImage(at: symlinkURL)) { error in
            guard case ImageBatchEngineError.isSymbolicLinkOrPackage = error else {
                XCTFail("Expected isSymbolicLinkOrPackage, got \(error)")
                return
            }
        }
    }
}
