import Foundation
import OCBackground

enum StyleJSONParser {
    static func parseRGBAColor(
        _ raw: JSONRPCValue?, defaultColor: (r: Double, g: Double, b: Double, a: Double)
    ) throws -> (r: Double, g: Double, b: Double, a: Double) {
        guard let raw else { return defaultColor }
        guard
            let dict = raw.objectValue,
            let red = (dict["r"] ?? dict["red"])?.doubleValue,
            let green = (dict["g"] ?? dict["green"])?.doubleValue,
            let blue = (dict["b"] ?? dict["blue"])?.doubleValue
        else {
            throw MCPProtocolError.invalidParams("color must be an object with numeric r, g, b (0...1)")
        }
        let alpha = (dict["a"] ?? dict["alpha"])?.doubleValue ?? 1
        guard (0...1).contains(red), (0...1).contains(green), (0...1).contains(blue), (0...1).contains(alpha) else {
            throw MCPProtocolError.invalidParams("color channels must be finite values in 0...1")
        }
        return (red, green, blue, alpha)
    }

    static func parseBackgroundStyle(
        _ dict: [String: JSONRPCValue],
        imageAssetHandler: ((String) throws -> String)? = nil
    ) throws -> BackgroundStyle? {
        if let enabled = dict["enabled"] {
            guard let boolValue = enabled.boolValue else {
                throw MCPProtocolError.invalidParams("background.enabled must be a boolean")
            }
            if !boolValue {
                return nil
            }
        }
        let padding = try optionalNonNegative(dict, "padding", default: 48)
        let cornerRadius = try optionalNonNegative(dict, "cornerRadius", default: 12)
        let shadowRadius = try optionalNonNegative(dict, "shadowRadius", default: 40)
        let shadowOpacity = try optionalUnit(dict, "shadowOpacity", default: 0.35)
        let shadowOffsetY = try optionalFinite(dict, "shadowOffsetY", default: 12)

        let alignment: BackgroundAlignment
        if let rawAlign = dict["alignment"] {
            guard let alignName = rawAlign.stringValue, let parsed = BackgroundAlignment(rawValue: alignName) else {
                throw MCPProtocolError.invalidParams("Invalid background alignment")
            }
            alignment = parsed
        } else {
            alignment = .center
        }

        let aspect: BackgroundAspect
        if let rawAspect = dict["aspect"] {
            aspect = try parseAspect(rawAspect)
        } else {
            aspect = .content
        }

        let contentOffsetX = try optionalFiniteOrNil(dict, "contentOffsetX")
        let contentOffsetY = try optionalFiniteOrNil(dict, "contentOffsetY")

        let fill: BackgroundFillSpec
        if let imagePathRaw = dict["imagePath"] {
            guard dict["color"] == nil, dict["designID"] == nil else {
                throw MCPProtocolError.invalidParams(
                    "background.imagePath cannot be combined with color or designID")
            }
            guard let imagePath = imagePathRaw.stringValue, !imagePath.isEmpty else {
                throw MCPProtocolError.invalidParams("background.imagePath must be a non-empty string")
            }
            guard let imageAssetHandler else {
                throw MCPProtocolError.invalidParams("background.imagePath is not supported here")
            }
            fill = .customImage(assetName: try imageAssetHandler(imagePath))
        } else if let colorRaw = dict["color"] {
            let color = try parseRGBAColor(colorRaw, defaultColor: (1, 1, 1, 1))
            fill = .color(red: color.r, green: color.g, blue: color.b, alpha: color.a)
        } else if let designRaw = dict["designID"] {
            guard let designID = designRaw.stringValue, BackgroundLibrary.design(id: designID) != nil else {
                throw MCPProtocolError.invalidParams("Unknown background designID")
            }
            fill = .library(designID: designID)
        } else {
            fill = .none
        }

        return BackgroundStyle(
            fill: fill,
            padding: padding,
            alignment: alignment,
            aspect: aspect,
            contentCornerRadius: cornerRadius,
            shadowRadius: shadowRadius,
            shadowOpacity: shadowOpacity,
            shadowOffsetY: shadowOffsetY,
            contentOffsetX: contentOffsetX,
            contentOffsetY: contentOffsetY)
    }

    static func parseAspect(_ raw: JSONRPCValue) throws -> BackgroundAspect {
        if let name = raw.stringValue {
            switch name {
            case "content": return .content
            case "square", "1:1": return .square
            case "4:3", "landscape4x3": return .landscape4x3
            case "3:4", "portrait3x4": return .portrait3x4
            case "16:9", "wide16x9": return .wide16x9
            case "9:16", "vertical9x16": return .vertical9x16
            case "5:4", "ratio5x4": return .ratio5x4
            case "4:5", "ratio4x5": return .ratio4x5
            default:
                throw MCPProtocolError.invalidParams("Unsupported background aspect: \(name)")
            }
        }
        guard
            let obj = raw.objectValue,
            let width = obj["width"]?.doubleValue, width.isFinite, width > 0,
            let height = obj["height"]?.doubleValue, height.isFinite, height > 0
        else {
            throw MCPProtocolError.invalidParams("background.aspect must be a preset name or {width, height} > 0")
        }
        return .ratio(width: width, height: height)
    }

    static func backgroundStyleToJSON(_ style: BackgroundStyle?) -> JSONRPCValue {
        guard let style else {
            return .null
        }
        var fillObj: [String: JSONRPCValue] = [:]
        switch style.fill {
        case .none:
            fillObj["kind"] = .string("none")
        case .color(let red, let green, let blue, let alpha):
            fillObj["kind"] = .string("color")
            fillObj["color"] = .object([
                "r": .number(red), "g": .number(green), "b": .number(blue), "a": .number(alpha),
            ])
        case .library(let designID):
            fillObj["kind"] = .string("library")
            fillObj["designID"] = .string(designID)
        case .customImage(let assetName):
            fillObj["kind"] = .string("customImage")
            fillObj["assetName"] = .string(assetName)
        }
        let aspectJSON: JSONRPCValue
        switch style.aspect {
        case .content:
            aspectJSON = .string("content")
        case .square:
            aspectJSON = .string("square")
        case .ratio(let width, let height):
            aspectJSON = .object(["width": .number(width), "height": .number(height)])
        }
        var obj: [String: JSONRPCValue] = [
            "fill": .object(fillObj),
            "padding": .number(style.padding),
            "alignment": .string(style.alignment.rawValue),
            "aspect": aspectJSON,
            "cornerRadius": .number(style.contentCornerRadius),
            "shadowRadius": .number(style.shadowRadius),
            "shadowOpacity": .number(style.shadowOpacity),
            "shadowOffsetY": .number(style.shadowOffsetY),
        ]
        if let x = style.contentOffsetX {
            obj["contentOffsetX"] = .number(x)
        }
        if let y = style.contentOffsetY {
            obj["contentOffsetY"] = .number(y)
        }
        return .object(obj)
    }

    static func optionalNonNegative(
        _ dict: [String: JSONRPCValue], _ key: String, default fallback: Double
    ) throws -> Double {
        guard let raw = dict[key] else { return fallback }
        guard let value = raw.doubleValue, value.isFinite, value >= 0 else {
            throw MCPProtocolError.invalidParams("\(key) must be a finite non-negative number")
        }
        return value
    }

    static func optionalUnit(
        _ dict: [String: JSONRPCValue], _ key: String, default fallback: Double
    ) throws -> Double {
        guard let raw = dict[key] else { return fallback }
        guard let value = raw.doubleValue, value.isFinite, (0...1).contains(value) else {
            throw MCPProtocolError.invalidParams("\(key) must be in 0...1")
        }
        return value
    }

    static func optionalFinite(
        _ dict: [String: JSONRPCValue], _ key: String, default fallback: Double
    ) throws -> Double {
        guard let raw = dict[key] else { return fallback }
        guard let value = raw.doubleValue, value.isFinite else {
            throw MCPProtocolError.invalidParams("\(key) must be a finite number")
        }
        return value
    }

    static func optionalFiniteOrNil(_ dict: [String: JSONRPCValue], _ key: String) throws -> Double? {
        guard let raw = dict[key] else { return nil }
        if case .null = raw { return nil }
        guard let value = raw.doubleValue, value.isFinite else {
            throw MCPProtocolError.invalidParams("\(key) must be a finite number")
        }
        return value
    }
}
