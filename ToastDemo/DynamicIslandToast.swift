// xcode: set sdk=iOS

//
//  DynamicIslandToast.swift
//  Drop-in Dynamic Island toast system for SwiftUI (iOS 16.1+)
//
//  Usage:
//    1. Add `.dynamicIslandToasts()` to your root view (once).
//    2. Call `ToastCenter.shared.show(icon:title:message:tint:)` from anywhere.
//

import SwiftUI
import UIKit
import Combine

// MARK: - Model

struct IslandToast: Identifiable, Equatable {
    let id = UUID()
    var icon: String
    var title: String
    var message: String? = nil
    var tint: Color = .white
    var duration: TimeInterval = 2.6
}

// MARK: - Animation

extension Animation {
    /// Fluid, Apple-like morph.
    static var island: Animation { .spring(response: 0.45, dampingFraction: 0.72, blendDuration: 0.25) }
    static var islandContent: Animation { .easeOut(duration: 0.22) }
}

// MARK: - Center (queue + lifecycle)

@MainActor
final class ToastCenter: ObservableObject {

    static let shared = ToastCenter()

    /// The toast whose content is currently rendered. Stays set while collapsing.
    @Published private(set) var current: IslandToast?
    /// Whether the pill is expanded.
    @Published private(set) var isShowing = false

    private var queue: [IslandToast] = []
    private var timer: Task<Void, Never>?

    private init() {}

    func show(_ toast: IslandToast) {
        if isShowing || current != nil {
            queue.append(toast)
        } else {
            present(toast)
        }
    }

    func show(icon: String,
              title: String,
              message: String? = nil,
              tint: Color = .white,
              duration: TimeInterval = 2.6) {
        show(IslandToast(icon: icon, title: title, message: message, tint: tint, duration: duration))
    }

    func dismiss() {
        guard isShowing else { return }
        timer?.cancel()
        timer = nil

        withAnimation(.island) { isShowing = false }
//        withAnimation { isShowing = false }

        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 480_000_000)
            guard !isShowing else { return }      // something new took over
            current = nil
            if queue.isEmpty {
                // Give the status bar back to the app.
                ToastWindowInstaller.setVisible(false)
            } else {
                try? await Task.sleep(nanoseconds: 150_000_000)
                present(queue.removeFirst())
            }
        }
    }

    private func present(_ toast: IslandToast) {
        current = toast

        // Take over the screen *before* animating, so the collapsed pill is on
        // screen for one frame and the morph starts from the island.
        ToastWindowInstaller.setVisible(true)

        Task { @MainActor in
            withAnimation(.island) { isShowing = true }
            UIImpactFeedbackGenerator(style: .soft).impactOccurred()
        }

        timer?.cancel()
        timer = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(toast.duration * 1_000_000_000))
            guard !Task.isCancelled else { return }
            dismiss()
        }
    }
}

// MARK: - Device metrics

enum IslandMetrics {

    /// Hardware Dynamic Island, measured in points.
    /// iPhone 14/15/16 Pro & 15/16: 125.83 x 36.67, horizontally centred.
    /// (393 screen width - 125.83) / 2 == 133.585 on each side — exact.
    static let hardwareSize = CGSize(width: 125.83, height: 36.67)

    /// The pill is drawn this many points *inside* the hardware island on every
    /// edge, so anti-aliasing can never leak past the real cutout. Raise it to
    /// 1.0 if you can still catch an edge on a white background.
    static var inset: CGFloat = 0

    static var safeTop: CGFloat {
        UIApplication.shared.activeWindow?.safeAreaInsets.top ?? 20
    }

    /// Dynamic Island devices report a 59pt top inset (62pt on iPhone 16 Pro).
    /// Notched devices report 44–50.
    static var hasDynamicIsland: Bool {
        UIDevice.current.userInterfaceIdiom == .phone && safeTop >= 51
    }

    /// Distance from the very top of the display to the top of the island.
    /// 59 -> 11.0 (14/15 Pro, 15/16), 62 -> 14.0 (16 Pro / 16 Pro Max).
    static var islandTop: CGFloat {
        hasDynamicIsland ? safeTop - 48 : max(safeTop - 6, 12)
    }

    static var collapsedSize: CGSize {
        guard hasDynamicIsland else { return hardwareSize }
        return CGSize(width: hardwareSize.width - inset * 2,
                      height: hardwareSize.height - inset * 2)
    }

    static var topPadding: CGFloat {
        hasDynamicIsland ? islandTop + inset : islandTop
    }

    static func expandedWidth(container: CGFloat) -> CGFloat {
        min(container - 24, 400)
    }

    /// The hardware island is opaque and always drawn on top of the app, so
    /// nothing readable may sit in the top `hardwareSize.height` points of the
    /// expanded pill. Content is pushed below it.
    static var contentTopInset: CGFloat {
        hasDynamicIsland ? hardwareSize.height : 0
    }

    /// Height of the readable area underneath the island.
    static func contentHeight(for toast: IslandToast?) -> CGFloat {
        toast?.message == nil ? 50 : 62
    }

    static func expandedHeight(for toast: IslandToast?) -> CGFloat {
        contentTopInset + contentHeight(for: toast)
    }
}

extension UIApplication {
    var activeWindow: UIWindow? {
        let windows = connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
        return windows.first { $0.isKeyWindow } ?? windows.first
    }
}

// MARK: - The pill

struct IslandToastView: View {

    let availableWidth: CGFloat

    @ObservedObject private var center = ToastCenter.shared
    @State private var dragOffset: CGFloat = 0

    private var toast: IslandToast? { center.current }
    private var showing: Bool { center.isShowing }
    private var hasIsland: Bool { IslandMetrics.hasDynamicIsland }

    private var expandedWidth: CGFloat { IslandMetrics.expandedWidth(container: availableWidth) }
    private var expandedHeight: CGFloat { IslandMetrics.expandedHeight(for: toast) }

    private var width: CGFloat {
        showing ? expandedWidth : IslandMetrics.collapsedSize.width
    }

    private var height: CGFloat {
        showing ? expandedHeight : IslandMetrics.collapsedSize.height
    }

    var body: some View {
        ZStack {
            // .circular gives a true stadium shape — exactly like the hardware
            // cutout. .continuous would flatten the ends and show corners.
            Capsule(style: .circular)
                .fill(Color.black)

            if let toast {
                content(toast)
                    // Always lay the text out at the *expanded* size. Without
                    // this the HStack is measured against the collapsed 125pt
                    // pill mid-animation and the title gets truncated for good.
                    .frame(width: expandedWidth, height: expandedHeight)
                    .frame(width: expandedWidth, height: expandedHeight, alignment: .bottom)
                    .opacity(showing ? 1 : 0)
                    .blur(radius: showing ? 0 : 6)
                    .scaleEffect(showing ? 1 : 0.85)
//                    .animation(.islandContent, value: showing)
            }
        }
        .frame(width: width, height: height)
        .clipShape(Capsule(style: .circular))
        // Shadow only once we're clear of the cutout, otherwise it haloes the island.
        .shadow(color: .black.opacity(showing ? 0.28 : 0), radius: 14, y: 8)
        .compositingGroup()
        // On non-Dynamic-Island devices there is no hardware pill to hide behind.
        .opacity(hasIsland || showing ? 1 : 0)
        .scaleEffect(hasIsland || showing ? 1 : 0.6, anchor: .top)
        .offset(y: min(dragOffset, 12))
        .contentShape(Capsule(style: .circular))
        .gesture(
            DragGesture()
                .onChanged { value in
                    guard showing else { return }
                    dragOffset = value.translation.height * 0.35
                }
                .onEnded { value in
                    withAnimation(.island) { dragOffset = 0 }
                    if showing, value.translation.height < -20 { center.dismiss() }
                }
        )
        .onTapGesture { if showing { center.dismiss() } }
        .animation(.island, value: showing)
        .animation(.island, value: height)
    }

    @ViewBuilder
    private func content(_ toast: IslandToast) -> some View {
        HStack(spacing: 12) {
            Image(systemName: toast.icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(toast.tint)
                .frame(width: 32, height: 32)
                .background(toast.tint.opacity(0.18), in: Circle())

            VStack(alignment: .leading, spacing: 1) {
                Text(toast.title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    // A long title wraps to a second line when there's no
                    // subtitle, and shrinks a little before it ever truncates.
                    .lineLimit(toast.message == nil ? 2 : 1)
                if let message = toast.message {
                    Text(message)
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.6))
                        .lineLimit(1)
                }
            }
            .minimumScaleFactor(0.8)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 0)
        }
        // Extra trailing inset: the capsule's curved end eats into the corners,
        // so text needs more clearance on the right than on the left.
        .padding(.leading, 13)
        .padding(.trailing, 20)
        .padding(.top, 20)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Overlay root

struct ToastRootView: View {
    var body: some View {
        GeometryReader { proxy in
            VStack(spacing: 0) {
                IslandToastView(availableWidth: proxy.size.width)
                    .padding(.top, IslandMetrics.topPadding)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity)
        }
        .ignoresSafeArea()
    }
}

// MARK: - Pass-through window (shows above sheets, alerts, everything)

final class PassThroughWindow: UIWindow {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard let hit = super.hitTest(point, with: event) else { return nil }
        return rootViewController?.view === hit ? nil : hit
    }
}

/// The status bar belongs to whichever visible window sits highest in the
/// scene. Because this window outranks the app's, it — not the app's root
/// view — is the one that has to ask for the status bar to be hidden.
/// The window is only on screen while a toast is up, so the app keeps full
/// control of the status bar the rest of the time.
final class ToastHostingController<Content: View>: UIHostingController<Content> {
    override var prefersStatusBarHidden: Bool { true }
    override var preferredStatusBarUpdateAnimation: UIStatusBarAnimation { .fade }
    override var childForStatusBarHidden: UIViewController? { nil }
    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }
}

@MainActor
enum ToastWindowInstaller {
    private static var window: PassThroughWindow?

    static func install(in scene: UIWindowScene) {
        guard window == nil else { return }

        let host = ToastHostingController(rootView: ToastRootView())
        host.view.backgroundColor = .clear
        if #available(iOS 16.4, *) { host.safeAreaRegions = [] }

        let w = PassThroughWindow(windowScene: scene)
        w.rootViewController = host
        // Above alerts *and* the status bar layer.
        w.windowLevel = UIWindow.Level(rawValue: UIWindow.Level.statusBar.rawValue + 100)
        w.isHidden = true          // idle: the app owns the status bar
        window = w
    }

    static func setVisible(_ visible: Bool) {
        if window == nil, let scene = UIApplication.shared.activeWindow?.windowScene {
            install(in: scene)          // lazy fallback
        }
        guard let window, window.isHidden == visible else { return }
        window.isHidden = !visible
        window.rootViewController?.setNeedsStatusBarAppearanceUpdate()
    }
}

private struct ToastWindowInstallerView: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView {
        let view = UIView(frame: .zero)
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        DispatchQueue.main.async {
            if let scene = uiView.window?.windowScene {
                ToastWindowInstaller.install(in: scene)
            }
        }
    }
}

// MARK: - Entry point

private struct DynamicIslandToastsModifier: ViewModifier {
    @ObservedObject private var center = ToastCenter.shared

    func body(content: Content) -> some View {
        content
            .background(ToastWindowInstallerView())
            // iOS renders the status bar above every app window, so the only way
            // to sit on top of the clock/battery is to fade them out while the
            // toast is expanded. The top safe-area inset is unchanged on
            // Dynamic Island / notched devices, so nothing reflows.
            .statusBarHidden(center.isShowing)
            .animation(.easeInOut(duration: 0.2), value: center.isShowing)
    }
}

public extension View {
    /// Attach once to your root view.
    func dynamicIslandToasts() -> some View {
        modifier(DynamicIslandToastsModifier())
    }
}

#Preview {
    ContentView().dynamicIslandToasts()
}
