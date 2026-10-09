import CoreGraphics
import Foundation

/// Background design categories in the built-in library.
public enum BackgroundCategory: String, Sendable, Hashable, Equatable, Codable {
    case solid
    case gradient
    case waves
    case mesh
}

/// One procedural design specification. Designs are original
/// parameterized specs — the Swift constants below are the art source,
/// rendered at any size — never copied assets.
public struct BackgroundDesign: Sendable, Hashable, Equatable, Codable {
    public var id: String
    public var name: String
    public var category: BackgroundCategory
    public var spec: BackgroundSpec

    public init(id: String, name: String, category: BackgroundCategory, spec: BackgroundSpec) {
        self.id = id
        self.name = name
        self.category = category
        self.spec = spec
    }
}

/// Procedural fill specification. All stops are sRGB 0…1.
public enum BackgroundSpec: Sendable, Hashable, Equatable, Codable {
    case solid(red: Double, green: Double, blue: Double)
    case linear(stops: [GradientStop], angleDegrees: Double)
    case radial(stops: [GradientStop], centerX: Double, centerY: Double)
    case waves(base: RGB, crest: RGB, count: Int, amplitude: Double, angleDegrees: Double)
    case mesh(corners: [RGB])
}

/// One gradient stop.
public struct GradientStop: Sendable, Hashable, Equatable, Codable {
    public var position: Double
    public var color: RGB

    public init(position: Double, color: RGB) {
        self.position = position
        self.color = color
    }
}

/// sRGB triple, 0…1.
public struct RGB: Sendable, Hashable, Equatable, Codable {
    public var red: Double
    public var green: Double
    public var blue: Double

    public init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }
}

/// The built-in library: 24 original designs. IDs are stable; the
/// settings layer and presets reference designs by ID.
public enum BackgroundLibrary {
    public static let allDesigns: [BackgroundDesign] = [
        // Solids.
        BackgroundDesign(
            id: "solid-graphite", name: "Graphite", category: .solid, spec: .solid(red: 0.13, green: 0.13, blue: 0.15)),
        BackgroundDesign(
            id: "solid-fog", name: "Fog", category: .solid, spec: .solid(red: 0.93, green: 0.94, blue: 0.96)),
        BackgroundDesign(
            id: "solid-ink", name: "Ink", category: .solid, spec: .solid(red: 0.07, green: 0.10, blue: 0.18)),
        BackgroundDesign(
            id: "solid-moss", name: "Moss", category: .solid, spec: .solid(red: 0.16, green: 0.23, blue: 0.18)),
        BackgroundDesign(
            id: "solid-clay", name: "Clay", category: .solid, spec: .solid(red: 0.42, green: 0.24, blue: 0.18)),
        BackgroundDesign(
            id: "solid-sand", name: "Sand", category: .solid, spec: .solid(red: 0.90, green: 0.84, blue: 0.74)),
        // Linear gradients.
        BackgroundDesign(
            id: "linear-dusk", name: "Dusk", category: .gradient,
            spec: .linear(
                stops: [
                    GradientStop(position: 0, color: RGB(red: 0.10, green: 0.12, blue: 0.32)),
                    GradientStop(position: 0.55, color: RGB(red: 0.24, green: 0.20, blue: 0.52)),
                    GradientStop(position: 1, color: RGB(red: 0.62, green: 0.30, blue: 0.55)),
                ], angleDegrees: 135)),
        BackgroundDesign(
            id: "linear-tide", name: "Tide", category: .gradient,
            spec: .linear(
                stops: [
                    GradientStop(position: 0, color: RGB(red: 0.05, green: 0.25, blue: 0.45)),
                    GradientStop(position: 1, color: RGB(red: 0.15, green: 0.65, blue: 0.75)),
                ], angleDegrees: 90)),
        BackgroundDesign(
            id: "linear-ember", name: "Ember", category: .gradient,
            spec: .linear(
                stops: [
                    GradientStop(position: 0, color: RGB(red: 0.45, green: 0.10, blue: 0.08)),
                    GradientStop(position: 1, color: RGB(red: 0.95, green: 0.55, blue: 0.20)),
                ], angleDegrees: 45)),
        BackgroundDesign(
            id: "linear-meadow", name: "Meadow", category: .gradient,
            spec: .linear(
                stops: [
                    GradientStop(position: 0, color: RGB(red: 0.10, green: 0.35, blue: 0.20)),
                    GradientStop(position: 1, color: RGB(red: 0.55, green: 0.80, blue: 0.35)),
                ], angleDegrees: 120)),
        BackgroundDesign(
            id: "linear-frost", name: "Frost", category: .gradient,
            spec: .linear(
                stops: [
                    GradientStop(position: 0, color: RGB(red: 0.82, green: 0.89, blue: 0.96)),
                    GradientStop(position: 1, color: RGB(red: 0.60, green: 0.72, blue: 0.86)),
                ], angleDegrees: 90)),
        BackgroundDesign(
            id: "linear-plum", name: "Plum", category: .gradient,
            spec: .linear(
                stops: [
                    GradientStop(position: 0, color: RGB(red: 0.20, green: 0.08, blue: 0.28)),
                    GradientStop(position: 0.5, color: RGB(red: 0.38, green: 0.14, blue: 0.44)),
                    GradientStop(position: 1, color: RGB(red: 0.12, green: 0.10, blue: 0.22)),
                ], angleDegrees: 160)),
        // Radial gradients.
        BackgroundDesign(
            id: "radial-lantern", name: "Lantern", category: .gradient,
            spec: .radial(
                stops: [
                    GradientStop(position: 0, color: RGB(red: 1.0, green: 0.88, blue: 0.66)),
                    GradientStop(position: 1, color: RGB(red: 0.30, green: 0.16, blue: 0.10)),
                ], centerX: 0.5, centerY: 0.35)),
        BackgroundDesign(
            id: "radial-abyss", name: "Abyss", category: .gradient,
            spec: .radial(
                stops: [
                    GradientStop(position: 0, color: RGB(red: 0.16, green: 0.28, blue: 0.52)),
                    GradientStop(position: 1, color: RGB(red: 0.03, green: 0.05, blue: 0.12)),
                ], centerX: 0.5, centerY: 0.5)),
        BackgroundDesign(
            id: "radial-bloom", name: "Bloom", category: .gradient,
            spec: .radial(
                stops: [
                    GradientStop(position: 0, color: RGB(red: 0.98, green: 0.80, blue: 0.86)),
                    GradientStop(position: 1, color: RGB(red: 0.72, green: 0.38, blue: 0.55)),
                ], centerX: 0.3, centerY: 0.3)),
        // Waves.
        BackgroundDesign(
            id: "waves-harbor", name: "Harbor", category: .waves,
            spec: .waves(
                base: RGB(red: 0.06, green: 0.16, blue: 0.30),
                crest: RGB(red: 0.20, green: 0.55, blue: 0.75), count: 5, amplitude: 0.06, angleDegrees: 0)),
        BackgroundDesign(
            id: "waves-dune", name: "Dune", category: .waves,
            spec: .waves(
                base: RGB(red: 0.85, green: 0.72, blue: 0.52),
                crest: RGB(red: 0.65, green: 0.45, blue: 0.28), count: 6, amplitude: 0.05, angleDegrees: 0)),
        BackgroundDesign(
            id: "waves-aurora", name: "Aurora", category: .waves,
            spec: .waves(
                base: RGB(red: 0.04, green: 0.08, blue: 0.16),
                crest: RGB(red: 0.25, green: 0.85, blue: 0.55), count: 4, amplitude: 0.09, angleDegrees: 12)),
        BackgroundDesign(
            id: "waves-coral", name: "Coral", category: .waves,
            spec: .waves(
                base: RGB(red: 0.98, green: 0.92, blue: 0.88),
                crest: RGB(red: 0.95, green: 0.45, blue: 0.40), count: 7, amplitude: 0.04, angleDegrees: 0)),
        // Meshes (bilinear corner blends).
        BackgroundDesign(
            id: "mesh-orchard", name: "Orchard", category: .mesh,
            spec: .mesh(corners: [
                RGB(red: 0.15, green: 0.35, blue: 0.20), RGB(red: 0.55, green: 0.75, blue: 0.30),
                RGB(red: 0.90, green: 0.80, blue: 0.45), RGB(red: 0.25, green: 0.45, blue: 0.25),
            ])),
        BackgroundDesign(
            id: "mesh-harbor-night", name: "Harbor Night", category: .mesh,
            spec: .mesh(corners: [
                RGB(red: 0.05, green: 0.10, blue: 0.25), RGB(red: 0.10, green: 0.25, blue: 0.45),
                RGB(red: 0.30, green: 0.20, blue: 0.45), RGB(red: 0.03, green: 0.06, blue: 0.15),
            ])),
        BackgroundDesign(
            id: "mesh-ember-field", name: "Ember Field", category: .mesh,
            spec: .mesh(corners: [
                RGB(red: 0.50, green: 0.12, blue: 0.10), RGB(red: 0.90, green: 0.50, blue: 0.20),
                RGB(red: 0.95, green: 0.80, blue: 0.45), RGB(red: 0.35, green: 0.15, blue: 0.25),
            ])),
        BackgroundDesign(
            id: "mesh-glacier", name: "Glacier", category: .mesh,
            spec: .mesh(corners: [
                RGB(red: 0.75, green: 0.86, blue: 0.94), RGB(red: 0.90, green: 0.95, blue: 0.98),
                RGB(red: 0.55, green: 0.70, blue: 0.85), RGB(red: 0.80, green: 0.90, blue: 0.95),
            ])),
        BackgroundDesign(
            id: "mesh-ink-rose", name: "Ink Rose", category: .mesh,
            spec: .mesh(corners: [
                RGB(red: 0.12, green: 0.08, blue: 0.16), RGB(red: 0.45, green: 0.18, blue: 0.35),
                RGB(red: 0.85, green: 0.55, blue: 0.60), RGB(red: 0.20, green: 0.12, blue: 0.28),
            ])),
    ]

    public static func design(id: String) -> BackgroundDesign? {
        allDesigns.first { $0.id == id }
    }
}
