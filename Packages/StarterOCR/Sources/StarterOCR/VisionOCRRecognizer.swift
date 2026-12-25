import CoreGraphics
import Foundation
import ImageIO
import Vision

/// On-device OCR using Vision; images never leave the device during recognition.
public struct VisionOCRRecognizer: OCRRecognizing {
    public var languages: [String]
    public var usesLanguageCorrection: Bool

    public init(languages: [String] = ["zh-Hans", "en-US"], usesLanguageCorrection: Bool = true) {
        self.languages = languages
        self.usesLanguageCorrection = usesLanguageCorrection
    }

    public func recognize(imageData: Data) async throws -> OCRPage {
        try Task.checkCancellation()
        guard
            let source = CGImageSourceCreateWithData(imageData as CFData, nil),
            let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else {
            throw OCRError.invalidImage
        }

        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let orientationValue = properties?[kCGImagePropertyOrientation] as? UInt32 ?? 1
        let orientation = CGImagePropertyOrientation(rawValue: orientationValue) ?? .up

        return try autoreleasepool {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = usesLanguageCorrection
            if let supported = try? request.supportedRecognitionLanguages(),
               !supported.isEmpty {
                let wanted = languages.filter { supported.contains($0) }
                if !wanted.isEmpty {
                    request.recognitionLanguages = wanted
                }
            }

            let handler = VNImageRequestHandler(cgImage: cgImage, orientation: orientation, options: [:])
            do {
                try handler.perform([request])
            } catch {
                throw OCRError.failed(error.localizedDescription)
            }

            let observations = request.results ?? []
            let lines = observations.compactMap { observation -> OCRLine? in
                guard let candidate = observation.topCandidates(1).first else { return nil }
                let box = observation.boundingBox
                return OCRLine(
                    text: candidate.string,
                    boundingBox: OCRRect(
                        x: box.origin.x,
                        y: 1.0 - box.origin.y - box.height,
                        width: box.width,
                        height: box.height
                    ),
                    confidence: Double(candidate.confidence)
                )
            }
            .sorted { lhs, rhs in
                if abs(lhs.boundingBox.y - rhs.boundingBox.y) > 0.02 {
                    return lhs.boundingBox.y < rhs.boundingBox.y
                }
                return lhs.boundingBox.x < rhs.boundingBox.x
            }

            guard !lines.isEmpty else {
                throw OCRError.noText
            }
            return OCRPage(
                lines: lines,
                pixelWidth: cgImage.width,
                pixelHeight: cgImage.height
            )
        }
    }
}

public extension OCRRecognizing {
    /// Recognizes multiple images as one document, preserving page order.
    func recognizeDocument(imageData: [Data]) async throws -> OCRDocument {
        var pages: [OCRPage] = []
        for data in imageData {
            pages.append(try await recognize(imageData: data))
        }
        return OCRDocument(pages: pages)
    }
}

/// Downsizes very large captures before OCR to keep recognition latency predictable.
public enum OCRImagePreprocessor {
    public static func prepare(
        data: Data,
        maxPixelSize: Int = 2_048,
        jpegQuality: Double = 0.85
    ) throws -> Data {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            throw OCRError.invalidImage
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw OCRError.invalidImage
        }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, "public.jpeg" as CFString, 1, nil) else {
            throw OCRError.invalidImage
        }
        let properties: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: jpegQuality]
        CGImageDestinationAddImage(destination, thumbnail, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw OCRError.invalidImage
        }
        return output as Data
    }
}