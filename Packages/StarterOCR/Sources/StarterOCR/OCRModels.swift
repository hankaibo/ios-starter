import Foundation

public struct OCRRect: Codable, Sendable, Equatable {
    /// Normalized top-left origin coordinates in 0...1.
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

public struct OCRLine: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var text: String
    public var boundingBox: OCRRect
    public var confidence: Double

    public init(id: UUID = UUID(), text: String, boundingBox: OCRRect, confidence: Double) {
        self.id = id
        self.text = text
        self.boundingBox = boundingBox
        self.confidence = confidence
    }
}

public struct OCRPage: Codable, Sendable, Equatable {
    public var lines: [OCRLine]
    public var pixelWidth: Int?
    public var pixelHeight: Int?

    public init(lines: [OCRLine], pixelWidth: Int? = nil, pixelHeight: Int? = nil) {
        self.lines = lines
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
    }

    public var text: String {
        lines.map(\.text).joined(separator: "\n")
    }
}

public struct OCRDocument: Codable, Sendable, Equatable {
    public var pages: [OCRPage]

    public init(pages: [OCRPage]) {
        self.pages = pages
    }

    public var text: String {
        pages.map(\.text).joined(separator: "\n\n")
    }

    public var isEmpty: Bool {
        pages.allSatisfy { $0.lines.isEmpty }
    }
}

public enum OCRError: Error, LocalizedError, Sendable {
    case invalidImage
    case noText
    case failed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidImage: return "The selected image could not be decoded."
        case .noText: return "No text was recognized. Try a clearer photo."
        case .failed(let message): return message
        }
    }
}

public protocol OCRRecognizing: Sendable {
    func recognize(imageData: Data) async throws -> OCRPage
}