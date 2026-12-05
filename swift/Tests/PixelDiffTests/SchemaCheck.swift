import Foundation
import XCTest

/// Minimal JSON Schema checker for the subset used by docs/agent-report.schema.json:
/// type, required, additionalProperties: false, properties, items, enum, const, pattern,
/// minimum/maximum and local $ref. Returns a list of violations.
struct SchemaCheck {
    let root: [String: Any]

    init(url: URL) throws {
        root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }

    static func schemaURL(file: String = #filePath) throws -> URL {
        var dir = URL(fileURLWithPath: file).deletingLastPathComponent()
        while dir.path != "/" {
            let candidate = dir.appendingPathComponent("docs/agent-report.schema.json")
            if FileManager.default.fileExists(atPath: candidate.path) { return candidate }
            dir = dir.deletingLastPathComponent()
        }
        throw CocoaError(.fileNoSuchFile)
    }

    func validate(_ value: Any) -> [String] {
        var errors: [String] = []
        check(value, schema: root, path: "$", errors: &errors)
        return errors
    }

    /// JSONSerialization returns NSNumber for both numbers and booleans; `is Bool` would also
    /// match the numbers 0 and 1, so booleans are detected by their CoreFoundation type.
    private func isBoolean(_ value: Any) -> Bool {
        guard let number = value as? NSNumber else { return false }
        return CFGetTypeID(number) == CFBooleanGetTypeID()
    }

    private func isInteger(_ value: Any) -> Bool {
        guard let number = value as? NSNumber, !isBoolean(value) else { return false }
        return number.doubleValue.rounded() == number.doubleValue
    }

    private func resolve(_ schema: [String: Any]) -> [String: Any] {
        guard let ref = schema["$ref"] as? String, ref.hasPrefix("#/$defs/"),
              let defs = root["$defs"] as? [String: Any],
              let target = defs[String(ref.dropFirst("#/$defs/".count))] as? [String: Any] else { return schema }
        return target
    }

    private func check(_ value: Any, schema raw: [String: Any], path: String, errors: inout [String]) {
        let schema = resolve(raw)
        if let constant = schema["const"], "\(constant)" != "\(value)" { errors.append("\(path): expected const \(constant)") }
        if let options = schema["enum"] as? [String], !options.contains("\(value)") { errors.append("\(path): \(value) not in enum") }
        if let pattern = schema["pattern"] as? String, let text = value as? String,
           text.range(of: pattern, options: .regularExpression) == nil { errors.append("\(path): '\(text)' does not match \(pattern)") }
        if let number = value as? NSNumber, !isBoolean(value) {
            if let minimum = schema["minimum"] as? Double, number.doubleValue < minimum { errors.append("\(path): below minimum") }
            if let maximum = schema["maximum"] as? Double, number.doubleValue > maximum { errors.append("\(path): above maximum") }
        }
        switch schema["type"] as? String {
        case "object":
            guard let object = value as? [String: Any] else { errors.append("\(path): not an object"); return }
            let properties = schema["properties"] as? [String: Any] ?? [:]
            for key in schema["required"] as? [String] ?? [] where object[key] == nil { errors.append("\(path): missing \(key)") }
            for (key, child) in object {
                if let sub = properties[key] as? [String: Any] {
                    check(child, schema: sub, path: "\(path).\(key)", errors: &errors)
                } else if (schema["additionalProperties"] as? Bool) == false {
                    errors.append("\(path): unexpected key \(key)")
                }
            }
        case "array":
            guard let array = value as? [Any] else { errors.append("\(path): not an array"); return }
            if let items = schema["items"] as? [String: Any] {
                for (i, item) in array.enumerated() { check(item, schema: items, path: "\(path)[\(i)]", errors: &errors) }
            }
        case "string": if !(value is String) { errors.append("\(path): not a string") }
        case "boolean": if !isBoolean(value) { errors.append("\(path): not a boolean") }
        case "integer": if !isInteger(value) { errors.append("\(path): not an integer") }
        case "number": if !(value is NSNumber) || isBoolean(value) { errors.append("\(path): not a number") }
        default: break
        }
    }
}
