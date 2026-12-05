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
        GlassStyle(rawValue: UserDefaults.standard.string(forKey: PrefKey.glassStyle) ?? "") ?? .clear
    }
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
private func makeGlass(tint: Color?, interactive: Bool) -> Glass {
    var glass: Glass
    switch Brand.glass {
    case .clear: glass = .clear
    case .regular: glass = .regular
    case .tinted: glass = Glass.regular.tint(Brand.accent.opacity(0.22))
    }
    if let tint { glass = glass.tint(tint) }
    if interactive { glass = glass.interactive() }
    return glass
}
#endif

// MARK: Floating bars

/// Floating bars over the pages, styled like the controls in Apple's Portal:
/// clear Liquid Glass with nothing behind the labels, which glow in the
/// opposite color (dark labels with a white glow in light mode, white labels
/// with a dark glow in dark mode) so they read over white pages and dark
/// images alike. A tint fills the bar, e.g. the accent for an active button.
private struct FloatingBarModifier<S: Shape>: ViewModifier {
    let shape: S
    var tint: Color?
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        content
            .labelGlow(tint == nil ? (scheme == .dark ? .black : .white) : .black.opacity(0.5))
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
}

private struct BarGlass<S: Shape>: ViewModifier {
    let shape: S

    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            content.glassEffect(Brand.glass == .clear ? Glass.clear.interactive() : Glass.regular.interactive(), in: shape)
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
            .overlay { shape.stroke(Color.white.opacity(0.3), lineWidth: 0.6) }
            .shadow(color: .black.opacity(0.14), radius: 10, y: 4)
    }
}

extension View {
    /// A floating bar over the pages: clear glass with glowing labels.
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

    /// Liquid Glass on macOS 26; a translucent material with a hairline edge before that.
    @ViewBuilder
    func glassSurface<S: Shape>(_ shape: S, tint: Color? = nil, interactive: Bool = false) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            self.glassEffect(makeGlass(tint: tint, interactive: interactive), in: shape)
        } else {
            materialSurface(shape, tint: tint)
        }
        #else
        materialSurface(shape, tint: tint)
        #endif
    }

    private func materialSurface<S: Shape>(_ shape: S, tint: Color?) -> some View {
        self
            .background {
                ZStack {
                    switch Brand.glass {
                    case .clear: shape.fill(.ultraThinMaterial)
                    case .regular: shape.fill(.regularMaterial)
                    case .tinted:
                        shape.fill(.regularMaterial)
                        shape.fill(Brand.accent.opacity(0.1))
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

/// A capsule button inside a glass bar; selected buttons get the accent tint.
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
            .foregroundStyle(isSelected ? Color.white : Color.primary)
            .background {
                if isSelected {
                    Capsule().fill(Brand.accent.gradient)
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
