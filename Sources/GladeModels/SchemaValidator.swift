import Foundation

/// Checks a reply against a JSON Schema: required fields, types, enum values,
/// array counts, string lengths, and `additionalProperties: false`. Outside
/// servers differ in how strictly they follow schemas, and decoding alone does
/// not check enum values or limits. Domain checks (allowed code keys) are done
/// by GladeAssistant after decoding.
public enum SchemaValidator {
    public struct Failure: Error, Equatable, CustomStringConvertible {
        public let path: String
        public let message: String
        public var description: String { "\(path): \(message)" }
    }

    public static func validate(_ text: String, against schema: JSONValue) throws {
        let value: JSONValue
        do { value = try JSONValue.parse(text) } catch {
            throw Failure(path: "$", message: "not valid JSON")
        }
        try validate(value, schema, root: schema, path: "$")
    }

    // swiftlint:disable:next cyclomatic_complexity function_body_length
    static func validate(_ v: JSONValue, _ s: JSONValue, root: JSONValue, path: String) throws {
        if let ref = s["$ref"]?.stringValue {
            guard let resolved = resolve(ref, in: root) else {
                throw Failure(path: path, message: "unresolvable $ref \(ref)")
            }
            return try validate(v, resolved, root: root, path: path)
        }
        if case .array(let options)? = s["anyOf"] {
            for o in options where (try? validate(v, o, root: root, path: path)) != nil { return }
            throw Failure(path: path, message: "matches no anyOf option")
        }
        if case .array(let allowed)? = s["enum"], !allowed.contains(v) {
            throw Failure(path: path, message: "value not in enum")
        }
        if let c = s["const"], c != v { throw Failure(path: path, message: "value is not const") }

        let types: [String]
        switch s["type"] {
        case .string(let t)?: types = [t]
        case .array(let ts)?: types = ts.compactMap(\.stringValue)
        default: types = []
        }
        if !types.isEmpty, !types.contains(where: { matches(v, type: $0) }) {
            throw Failure(path: path, message: "expected \(types.joined(separator: "|"))")
        }

        switch v {
        case .object(let o):
            let props: [String: JSONValue]
            if case .object(let p)? = s["properties"] { props = p } else { props = [:] }
            if case .array(let req)? = s["required"] {
                for r in req.compactMap(\.stringValue) where o[r] == nil || o[r] == .null {
                    // An optional property may be listed as required with a nullable type.
                    if let ps = props[r], (try? validate(.null, ps, root: root, path: path)) != nil { continue }
                    throw Failure(path: "\(path).\(r)", message: "missing required field")
                }
            }
            if s["additionalProperties"] == .bool(false) {
                for k in o.keys where props[k] == nil {
                    throw Failure(path: "\(path).\(k)", message: "unexpected field")
                }
            }
            for (k, pv) in o { if let ps = props[k] { try validate(pv, ps, root: root, path: "\(path).\(k)") } }
        case .array(let a):
            if case .number(let max)? = s["maxItems"], Double(a.count) > max {
                throw Failure(path: path, message: "too many items")
            }
            if case .number(let min)? = s["minItems"], Double(a.count) < min {
                throw Failure(path: path, message: "too few items")
            }
            if let items = s["items"] {
                for (i, e) in a.enumerated() { try validate(e, items, root: root, path: "\(path)[\(i)]") }
            }
        case .string(let str):
            if case .number(let max)? = s["maxLength"], Double(str.count) > max {
                throw Failure(path: path, message: "string too long")
            }
        default: break
        }
    }

    /// Removes object keys the schema does not declare (recursively). Used for
    /// the on-device text fallback, where small models echo schema keywords.
    public static func prune(_ v: JSONValue, _ s: JSONValue, root: JSONValue) -> JSONValue {
        if let ref = s["$ref"]?.stringValue, let r = resolve(ref, in: root) { return prune(v, r, root: root) }
        switch v {
        case .object(let o):
            guard case .object(let props)? = s["properties"] else { return v }
            var out: [String: JSONValue] = [:]
            for (k, pv) in o { if let ps = props[k] { out[k] = prune(pv, ps, root: root) } }
            return .object(out)
        case .array(let a):
            guard let items = s["items"] else { return v }
            return .array(a.map { prune($0, items, root: root) })
        default:
            return v
        }
    }

    /// A compact, human-readable description of the expected JSON shape.
    public static func describe(_ s: JSONValue, root: JSONValue, depth: Int = 0) -> String {
        if let ref = s["$ref"]?.stringValue, let r = resolve(ref, in: root) { return describe(r, root: root, depth: depth) }
        if case .array(let e)? = s["enum"] { return e.compactMap(\.stringValue).map { "\"\($0)\"" }.joined(separator: " | ") }
        if case .array(let opts)? = s["anyOf"] {
            return opts.map { describe($0, root: root, depth: depth) }.joined(separator: " | ")
        }
        switch s["type"]?.stringValue {
        case "object"?:
            guard case .object(let props)? = s["properties"], depth < 4 else { return "{}" }
            let order: [String]
            if case .array(let req)? = s["required"] { order = req.compactMap(\.stringValue) } else { order = [] }
            let keys = order + props.keys.filter { !order.contains($0) }.sorted()
            let fields = keys.compactMap { k -> String? in
                guard let ps = props[k] else { return nil }
                let desc = ps["description"]?.stringValue.map { " /* \($0) */" } ?? ""
                return "\"\(k)\": \(describe(ps, root: root, depth: depth + 1))\(desc)"
            }
            return "{ " + fields.joined(separator: ", ") + " }"
        case "array"?:
            return "[ " + (s["items"].map { describe($0, root: root, depth: depth + 1) } ?? "") + ", ... ]"
        case "string"?: return "string"
        case "integer"?, "number"?: return "number"
        case "boolean"?: return "true | false"
        default: return "value"
        }
    }

    static func matches(_ v: JSONValue, type: String) -> Bool {
        switch (type, v) {
        case ("object", .object), ("array", .array), ("string", .string), ("boolean", .bool), ("null", .null):
            true
        case ("number", .number): true
        case ("integer", .number(let n)): n.rounded() == n
        default: false
        }
    }

    static func resolve(_ ref: String, in root: JSONValue) -> JSONValue? {
        guard ref.hasPrefix("#/") else { return nil }
        var cur: JSONValue? = root
        for part in ref.dropFirst(2).split(separator: "/") {
            cur = cur?[String(part).replacingOccurrences(of: "~1", with: "/").replacingOccurrences(of: "~0", with: "~")]
        }
        return cur
    }
}
