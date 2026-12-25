import Foundation
import StarterCore

/// Small JSON Schema subset sufficient for validating structured AI extraction results.
public indirect enum JSONSchema: Codable, Sendable, Equatable {
    case objectSchema(
        properties: [String: JSONSchema],
        required: [String],
        additionalProperties: Bool,
        description: String?
    )
    case arraySchema(items: JSONSchema, description: String?)
    case stringSchema(enumValues: [String]?, description: String?)
    case integerSchema(description: String?)
    case numberSchema(description: String?)
    case booleanSchema(description: String?)
    case nullSchema(description: String?)
    case anySchema(description: String?)

    public static let string = JSONSchema.stringSchema(enumValues: nil, description: nil)
    public static let integer = JSONSchema.integerSchema(description: nil)
    public static let number = JSONSchema.numberSchema(description: nil)
    public static let boolean = JSONSchema.booleanSchema(description: nil)
    public static let null = JSONSchema.nullSchema(description: nil)

    public static func object(
        properties: [String: JSONSchema],
        required: [String] = [],
        additionalProperties: Bool = true,
        description: String? = nil
    ) -> JSONSchema {
        .objectSchema(
            properties: properties,
            required: required,
            additionalProperties: additionalProperties,
            description: description
        )
    }

    public static func array(items: JSONSchema, description: String? = nil) -> JSONSchema {
        .arraySchema(items: items, description: description)
    }

    public static func string(enumValues: [String], description: String? = nil) -> JSONSchema {
        .stringSchema(enumValues: enumValues, description: description)
    }

    enum CodingKeys: String, CodingKey {
        case type
        case properties
        case required
        case items
        case enumValues = "enum"
        case additionalProperties
        case description
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let type = try container.decodeIfPresent(String.self, forKey: .type)
        let description = try container.decodeIfPresent(String.self, forKey: .description)
        switch type {
        case "object":
            let properties = try container.decodeIfPresent([String: JSONSchema].self, forKey: .properties) ?? [:]
            let required = try container.decodeIfPresent([String].self, forKey: .required) ?? []
            let additional = try container.decodeIfPresent(Bool.self, forKey: .additionalProperties) ?? true
            self = .objectSchema(
                properties: properties,
                required: required,
                additionalProperties: additional,
                description: description
            )
        case "array":
            let items = try container.decodeIfPresent(JSONSchema.self, forKey: .items) ?? .anySchema(description: nil)
            self = .arraySchema(items: items, description: description)
        case "string":
            let values = try container.decodeIfPresent([String].self, forKey: .enumValues)
            self = .stringSchema(enumValues: values, description: description)
        case "integer":
            self = .integerSchema(description: description)
        case "number":
            self = .numberSchema(description: description)
        case "boolean":
            self = .booleanSchema(description: description)
        case "null":
            self = .nullSchema(description: description)
        default:
            self = .anySchema(description: description)
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .objectSchema(let properties, let required, let additionalProperties, let description):
            try container.encode("object", forKey: .type)
            try container.encode(properties, forKey: .properties)
            try container.encode(required, forKey: .required)
            try container.encode(additionalProperties, forKey: .additionalProperties)
            try container.encodeIfPresent(description, forKey: .description)
        case .arraySchema(let items, let description):
            try container.encode("array", forKey: .type)
            try container.encode(items, forKey: .items)
            try container.encodeIfPresent(description, forKey: .description)
        case .stringSchema(let enumValues, let description):
            try container.encode("string", forKey: .type)
            try container.encodeIfPresent(enumValues, forKey: .enumValues)
            try container.encodeIfPresent(description, forKey: .description)
        case .integerSchema(let description):
            try container.encode("integer", forKey: .type)
            try container.encodeIfPresent(description, forKey: .description)
        case .numberSchema(let description):
            try container.encode("number", forKey: .type)
            try container.encodeIfPresent(description, forKey: .description)
        case .booleanSchema(let description):
            try container.encode("boolean", forKey: .type)
            try container.encodeIfPresent(description, forKey: .description)
        case .nullSchema(let description):
            try container.encode("null", forKey: .type)
            try container.encodeIfPresent(description, forKey: .description)
        case .anySchema(let description):
            try container.encodeIfPresent(description, forKey: .description)
        }
    }

    public func validate(_ value: JSONValue, path: String = "$") throws {
        switch self {
        case .anySchema:
            return

        case .objectSchema(let properties, let required, let additionalProperties, _):
            guard case .object(let object) = value else {
                throw JSONSchemaValidationError(path: path, message: "Expected object.")
            }
            for key in required where object[key] == nil {
                throw JSONSchemaValidationError(path: "\(path).\(key)", message: "Missing required field.")
            }
            for (key, child) in object {
                if let schema = properties[key] {
                    try schema.validate(child, path: "\(path).\(key)")
                } else if !additionalProperties {
                    throw JSONSchemaValidationError(path: "\(path).\(key)", message: "Additional property is not allowed.")
                }
            }

        case .arraySchema(let items, _):
            guard case .array(let array) = value else {
                throw JSONSchemaValidationError(path: path, message: "Expected array.")
            }
            for (index, child) in array.enumerated() {
                try items.validate(child, path: "\(path)[\(index)]")
            }

        case .stringSchema(let enumValues, _):
            guard case .string(let string) = value else {
                throw JSONSchemaValidationError(path: path, message: "Expected string.")
            }
            if let enumValues, !enumValues.contains(string) {
                throw JSONSchemaValidationError(
                    path: path,
                    message: "Value must be one of: \(enumValues.joined(separator: ", "))."
                )
            }

        case .integerSchema:
            guard case .number(let number) = value, number.rounded() == number else {
                throw JSONSchemaValidationError(path: path, message: "Expected integer.")
            }

        case .numberSchema:
            guard case .number = value else {
                throw JSONSchemaValidationError(path: path, message: "Expected number.")
            }

        case .booleanSchema:
            guard case .bool = value else {
                throw JSONSchemaValidationError(path: path, message: "Expected boolean.")
            }

        case .nullSchema:
            guard case .null = value else {
                throw JSONSchemaValidationError(path: path, message: "Expected null.")
            }
        }
    }
}

public struct JSONSchemaValidationError: Error, LocalizedError, Sendable, Equatable {
    public let path: String
    public let message: String

    public var errorDescription: String? {
        "Schema validation failed at \(path): \(message)"
    }
}