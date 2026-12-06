import AppKit
import SwiftUI

/// Brand colors. The accent is the violet UPDF-style highlight used for
/// selected tools, the active mode and primary buttons.
enum Brand {
    /// The appearance chosen in Settings; its theme sets the accent and canvas.
    static var theme: AppAppearance {
        AppAppearance(rawValue: UserDefaults.standard.string(forKey: PrefKey.appearance) ?? "") ?? .auto
    }
    static var glass: GlassStyle {
        GlassStyle(rawValue: UserDefaults.standard.string(forKey: PrefKey.glassStyle) ?? "") ?? .tinted
    }
    static var isTinted: Bool { glass == .tinted }
    /// The color of tinted glass: a milky white frost over whatever is behind it.
    static var glassTint: Color { .white.opacity(0.4) }
    /// Text and icons on glass. On white tinted glass: near-black in light
    /// mode (white labels vanish over white glass on a white page) and white
    /// in dark mode, where the glass is a gray frost. The usual label color otherwise.
    static var onGlass: Color { isTinted ? tintedInk : .primary }
    static var onGlassSecondary: Color { isTinted ? tintedInk.opacity(0.65) : .secondary }
    private static let tintedInk = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .white : NSColor(calibratedWhite: 0.12, alpha: 1)
    })
    /// A selected button on glass: a white pill with an accent label on tinted
    /// glass, an accent pill with a white label otherwise.
    static var selectedFillColor: Color { isTinted ? .white : accent }
    static var selectedFill: AnyShapeStyle {
        isTinted ? AnyShapeStyle(Color.white.opacity(0.94)) : AnyShapeStyle(accent.gradient)
    }
    static var selectedLabel: Color { isTinted ? accent : .white }
    static var accent: Color { theme.accent }
    static var accentSoft: Color { theme.accent.opacity(0.16) }
    static var canvas: Color { Color(nsColor: theme.canvas) }
    static let card = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(calibratedWhite: 0.19, alpha: 1)
            : NSColor.white
    })
}

#if compiler(>=6.2)
@available(macOS 26.0, *)
private func makeGlass(tint: Color?, interactive: Bool, subtle: Bool = false) -> Glass {
    var glass: Glass
    switch Brand.glass {
    case .clear: glass = .clear
    case .regular: glass = .regular
    case .tinted: glass = Glass.regular.tint(subtle ? Color.white.opacity(0.15) : Brand.glassTint)
    }
    if let tint { glass = glass.tint(tint) }
    if interactive { glass = glass.interactive() }
    return glass
}
#endif

// MARK: Floating bars

/// Floating bars over the pages. Tinted glass (the default) is white-frosted
/// glass; its labels are dark with a white halo in light mode and white with a
/// dark halo in dark mode. Clear glass
/// has nothing behind the labels, which glow in the opposite color so they
/// read over white pages and dark images alike. A tint fills the bar, e.g.
/// for an active button.
private struct FloatingBarModifier<S: Shape>: ViewModifier {
    let shape: S
    var tint: Color?
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        content
            .foregroundStyle(Brand.onGlass)
            .labelGlow(glow)
            // The labels and anything they open keep the window's appearance…
            .environment(\.colorScheme, scheme)
            .background {
                if let tint { shape.fill(tint.gradient) }
            }
            .modifier(BarGlass(shape: shape))
            // …while clear glass is drawn in its light form: in the dark form
            // macOS darkens it to near black.
            .environment(\.colorScheme, Brand.glass == .clear ? .light : scheme)
    }

    private var glow: Color {
        if Brand.isTinted {
            guard tint == nil else { return .black.opacity(0.12) }
            return scheme == .dark ? .black.opacity(0.5) : .white
        }
        return tint == nil ? (scheme == .dark ? .black : .white) : .black.opacity(0.5)
    }
}

private struct OnGlassLabels: ViewModifier {
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        if Brand.isTinted {
            content
                .foregroundStyle(Brand.onGlass)
                .labelGlow(scheme == .dark ? .black.opacity(0.5) : .white)
        } else {
            content
        }
    }
}

private struct BarGlass<S: Shape>: ViewModifier {
    let shape: S

    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            content.glassEffect(makeGlass(tint: nil, interactive: true), in: shape)
        } else {
            fallback(content)
        }
        #else
        fallback(content)
        #endif
    }

    private func fallback(_ content: Content) -> some View {
        content
            .background { shape.fill(Brand.glass == .clear ? Material.ultraThinMaterial : Material.regularMaterial) }
            .background { if Brand.isTinted { shape.fill(Brand.glassTint) } }
            .overlay { shape.stroke(Color.white.opacity(0.3), lineWidth: 0.6) }
            .shadow(color: .black.opacity(0.14), radius: 10, y: 4)
    }
}

extension View {
    /// A floating bar over the pages: glass with white or glowing labels.
    func floatingBar<S: Shape>(_ shape: S, tint: Color? = nil) -> some View {
        modifier(FloatingBarModifier(shape: shape, tint: tint))
    }

    /// A soft halo around text and icons: a tight edge for crisp outlines and
    /// a wider haze that lifts them off whatever is under the glass.
    func labelGlow(_ color: Color) -> some View {
        compositingGroup()
            .shadow(color: color.opacity(0.9), radius: 0.8)
            .shadow(color: color.opacity(0.75), radius: 2.5)
            .shadow(color: color.opacity(0.45), radius: 6)
    }

    /// The label color and halo of tinted glass; nothing otherwise.
    /// For text and icons drawn on a `glassSurface`.
    func onGlassLabels() -> some View {
        modifier(OnGlassLabels())
    }

    /// Liquid Glass on macOS 26; a translucent material with a hairline edge before that.
    /// `subtle` keeps the tint faint, for large panels with ordinary content.
    @ViewBuilder
    func glassSurface<S: Shape>(_ shape: S, tint: Color? = nil, interactive: Bool = false,
                                subtle: Bool = false) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            self.glassEffect(makeGlass(tint: tint, interactive: interactive, subtle: subtle), in: shape)
        } else {
            materialSurface(shape, tint: tint, subtle: subtle)
        }
        #else
        materialSurface(shape, tint: tint, subtle: subtle)
        #endif
    }

    private func materialSurface<S: Shape>(_ shape: S, tint: Color?, subtle: Bool) -> some View {
        self
            .background {
                ZStack {
                    switch Brand.glass {
                    case .clear: shape.fill(.ultraThinMaterial)
                    case .regular: shape.fill(.regularMaterial)
                    case .tinted:
                        shape.fill(.regularMaterial)
                        shape.fill(subtle ? Color.white.opacity(0.1) : Brand.glassTint)
                    }
                    if let tint { shape.fill(tint.opacity(0.22)) }
                }
            }
            .overlay { shape.stroke(Color.white.opacity(0.28), lineWidth: 0.6) }
            .shadow(color: .black.opacity(0.14), radius: 10, y: 4)
    }

    /// `.glass` / `.glassProminent` button styles on macOS 26, bordered styles before.
    @ViewBuilder
    func glassButtonStyle(prominent: Bool = false) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            if prominent {
                self.buttonStyle(.glassProminent)
            } else if Brand.isTinted {
                // Tinted glass with white labels, like the toolbars.
                self.buttonStyle(.glassProminent).tint(Brand.glassTint)
            } else {
                self.buttonStyle(.glass)
            }
        } else if prominent {
            self.buttonStyle(.borderedProminent)
        } else {
            self.buttonStyle(.bordered)
        }
        #else
        if prominent {
            self.buttonStyle(.borderedProminent)
        } else {
            self.buttonStyle(.bordered)
        }
        #endif
    }
}

/// Groups glass elements so they blend and morph together on macOS 26.
struct GlassGroup<Content: View>: View {
    var spacing: CGFloat = 12
    @ViewBuilder var content: Content

    var body: some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) { content }
        } else {
            content
        }
        #else
        content
        #endif
    }
}

/// A colored rounded-square icon, used for tools in the Tools panel and on Home.
struct ToolTileIcon: View {
    let systemImage: String
    let colors: [Color]
    var size: CGFloat = 44

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
            .fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay {
                RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
                    .stroke(Color.white.opacity(0.35), lineWidth: 0.6)
            }
            .overlay {
                Image(systemName: systemImage)
                    .font(.system(size: size * 0.44, weight: .semibold))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.18), radius: 1, y: 1)
            }
            .frame(width: size, height: size)
            .shadow(color: (colors.last ?? .black).opacity(0.3), radius: 4, y: 2)
    }
}

/// An icon-and-label tile button.
struct ToolTile: View {
    let title: String
    let systemImage: String
    let colors: [Color]
    var action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 7) {
                ToolTileIcon(systemImage: systemImage, colors: colors)
                    .scaleEffect(hovering ? 1.08 : 1)
                Text(title)
                    .font(.system(size: 11.5))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: 84)
            }
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.spring(duration: 0.2)) { self.hovering = hovering }
        }
        .help(title)
    }
}

/// A capsule button inside a glass bar; selected buttons get a filled pill.
struct CapsuleBarButton: View {
    let title: String?
    let systemImage: String
    var isSelected = false
    /// The tooltip when there's no title shown.
    var tooltip: String?
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: systemImage)
                    .font(.system(size: 13, weight: .medium))
                if let title {
                    Text(title).font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            .padding(.horizontal, title == nil ? 9 : 12)
            .padding(.vertical, 7)
            .foregroundStyle(isSelected ? Brand.selectedLabel : Brand.onGlass)
            .background {
                if isSelected {
                    Capsule().fill(Brand.selectedFill)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(tooltip ?? title ?? "")
    }
}

/// Attaches a callback to the NSWindow hosting a SwiftUI view.
struct WindowReader: NSViewRepresentable {
    let onWindow: (NSWindow) -> Void

    func makeNSView(context: Context) -> ReaderView {
        let view = ReaderView()
        view.onWindow = onWindow
        return view
    }

    func updateNSView(_ view: ReaderView, context: Context) {}

    final class ReaderView: NSView {
        var onWindow: ((NSWindow) -> Void)?
        private weak var configured: NSWindow?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window, window !== configured else { return }
            configured = window
            let callback = onWindow
            DispatchQueue.main.async {
                MainActor.assumeIsolated { callback?(window) }
            }
        }
    }
}
