import AppKit
import SwiftUI

/// The Reduce Transparency setting, read live so surfaces honor it
/// without an app relaunch.
public enum OCReduceTransparency {
    @MainActor
    public static var isEnabled: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
    }
}

/// A visual-effect view that honors Reduce Transparency with an opaque
/// fallback, refreshing live when the setting changes.
public final class OCOpaqueFallbackEffectView: NSVisualEffectView {
    private let classicMaterial: NSVisualEffectView.Material
    // Written once on the main thread in init, cleared in deinit.
    private nonisolated(unsafe) var observation: NSObjectProtocol?
    private var opaqueFallback = false

    override public var isOpaque: Bool {
        opaqueFallback
    }

    public init(material: NSVisualEffectView.Material) {
        self.classicMaterial = material
        super.init(frame: .zero)
        state = .active
        MainActor.assumeIsolated {
            refresh()
        }
        observation = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            // The observer runs on the main queue, so the main-actor
            // refresh is safe to enter synchronously.
            MainActor.assumeIsolated {
                self?.refresh()
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("unavailable")
    }

    deinit {
        if let observation {
            NSWorkspace.shared.notificationCenter.removeObserver(observation)
        }
    }

    /// Reapplies the material for the current transparency setting.
    @MainActor
    public func refresh() {
        if OCReduceTransparency.isEnabled {
            material = .windowBackground
            blendingMode = .withinWindow
            opaqueFallback = true
        } else {
            material = classicMaterial
            blendingMode = .behindWindow
            opaqueFallback = false
        }
    }
}

/// Era-gated glass container (AppKit). On macOS 26+ the content sits in
/// an `NSGlassEffectView`; older systems get the classic material with
/// the Reduce Transparency opaque fallback.
public final class OCGlassBoxView: NSView {
    public init(material: NSVisualEffectView.Material, cornerRadius: CGFloat) {
        if #available(macOS 26, *) {
            let glass = NSGlassEffectView()
            glass.style = .regular
            glass.cornerRadius = cornerRadius
            super.init(frame: .zero)
            host(glass)
        } else {
            super.init(frame: .zero)
            host(OCOpaqueFallbackEffectView(material: material))
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("unavailable")
    }

    private func host(_ view: NSView) {
        view.translatesAutoresizingMaskIntoConstraints = false
        addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: leadingAnchor),
            view.trailingAnchor.constraint(equalTo: trailingAnchor),
            view.topAnchor.constraint(equalTo: topAnchor),
            view.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }
}

/// Era-gated material background: glass on macOS 26+, the classic
/// material (with the transparency fallback) below.
public struct OCMaterialBackground: NSViewRepresentable {
    private let material: NSVisualEffectView.Material
    private let cornerRadius: CGFloat

    public init(material: NSVisualEffectView.Material, cornerRadius: CGFloat) {
        self.material = material
        self.cornerRadius = cornerRadius
    }

    public func makeNSView(context: Context) -> OCGlassBoxView {
        OCGlassBoxView(material: material, cornerRadius: cornerRadius)
    }

    public func updateNSView(_ view: OCGlassBoxView, context: Context) {}
}

/// Classic-only material background for spec-pinned surfaces (HUD):
/// always the given material, with the transparency fallback.
public struct OCClassicMaterialBackground: NSViewRepresentable {
    private let material: NSVisualEffectView.Material

    public init(material: NSVisualEffectView.Material) {
        self.material = material
    }

    public func makeNSView(context: Context) -> OCOpaqueFallbackEffectView {
        OCOpaqueFallbackEffectView(material: material)
    }

    public func updateNSView(_ view: OCOpaqueFallbackEffectView, context: Context) {
        // SwiftUI hosts representables on the main thread.
        MainActor.assumeIsolated {
            view.refresh()
        }
    }
}

/// Era-gated glass surface (SwiftUI): Liquid Glass on macOS 26+, the
/// regular material below. SwiftUI materials flatten automatically
/// under Reduce Transparency, so no explicit fallback is needed here.
public struct OCGlassBackground<S: Shape>: View {
    private let shape: S

    public init(shape: S) {
        self.shape = shape
    }

    @ViewBuilder public var body: some View {
        if #available(macOS 26, *) {
            shape.fill(.clear).glassEffect(.regular, in: shape)
        } else {
            shape.fill(.regularMaterial)
        }
    }
}
