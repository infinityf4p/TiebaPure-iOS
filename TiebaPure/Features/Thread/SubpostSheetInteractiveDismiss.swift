import SwiftUI
import UIKit

enum SubpostSheetDismissPhase: String, Equatable {
    case idle
    case tracking
    case restoring
    case dismissing
}

enum SubpostSheetDismissAxis: Equatable {
    case rightSwipe
    case pullDown
}

// The animation callback and a delayed recovery can both arrive. Only the
// first signal for the current movement may release the sheet or its controls.
struct SubpostSheetAnimation {
    enum Completion: Equatable {
        case dismiss
        case restore
    }

    private(set) var generation: UInt = 0
    private(set) var pending: Completion?
    private(set) var observedTarget: CGFloat?

    var pendingGeneration: UInt? { pending == nil ? nil : generation }

    mutating func begin(_ completion: Completion, observing target: CGFloat? = nil) -> UInt {
        generation &+= 1
        pending = completion
        observedTarget = target
        return generation
    }

    mutating func take(generation: UInt) -> Completion? {
        guard self.generation == generation, let pending else { return nil }
        cancel()
        return pending
    }

    mutating func cancel() {
        pending = nil
        observedTarget = nil
    }
}

private struct SubpostLegacyAnimationCompletionObserver: AnimatableModifier {
    nonisolated var observedValue: CGFloat
    let targetValue: CGFloat?
    let generation: UInt
    let completion: @MainActor @Sendable (UInt) -> Void

    nonisolated var animatableData: CGFloat {
        get { observedValue }
        set {
            observedValue = newValue
            guard let targetValue,
                  abs(newValue - targetValue) <= 0.5 else { return }
            let completion = completion
            let generation = generation
            DispatchQueue.main.async {
                completion(generation)
            }
        }
    }

    func body(content: Content) -> some View {
        content
    }
}

struct SubpostSheetDismissAction {
    let handler: () -> Void

    func callAsFunction() {
        handler()
    }
}

private struct SubpostSheetDismissActionKey: EnvironmentKey {
    static var defaultValue: SubpostSheetDismissAction { .init(handler: {}) }
}

private extension EnvironmentValues {
    var subpostSheetDismissAction: SubpostSheetDismissAction {
        get { self[SubpostSheetDismissActionKey.self] }
        set { self[SubpostSheetDismissActionKey.self] = newValue }
    }
}

private struct SubpostSheetScrollTelemetryAction {
    // nil outside a reply sheet.
    var isDragging: Bool? = nil
    let onAtTopChange: (Bool) -> Void
    let onPanChange: (LegacyScrollPanEvent) -> Void
}

private struct SubpostSheetScrollTelemetryActionKey: EnvironmentKey {
    static var defaultValue: SubpostSheetScrollTelemetryAction {
        .init(onAtTopChange: { _ in }, onPanChange: { _ in })
    }
}

private extension EnvironmentValues {
    var subpostSheetScrollTelemetryAction: SubpostSheetScrollTelemetryAction {
        get { self[SubpostSheetScrollTelemetryActionKey.self] }
        set { self[SubpostSheetScrollTelemetryActionKey.self] = newValue }
    }
}

/// The row follows the finger during a scroll. Suppress accidental button
/// actions inside it while keeping the enclosing scroll view interactive.
struct SubpostSheetRowInteraction: ViewModifier {
    @Environment(\.subpostSheetScrollTelemetryAction) private var interaction

    func body(content: Content) -> some View {
        content.disabled(interaction.isDragging == true)
    }
}

/// A tracking gesture still disables actions, but it should not make text
/// and avatars look unavailable. Other screens keep the system plain style.
struct PostRowButtonAppearance: ViewModifier {
    @Environment(\.subpostSheetScrollTelemetryAction) private var interaction

    @ViewBuilder
    func body(content: Content) -> some View {
        if let dragging = interaction.isDragging {
            content.buttonStyle(SubpostButtonStyle(isDragging: dragging))
        } else {
            content.buttonStyle(.plain)
        }
    }

    private struct SubpostButtonStyle: ButtonStyle {
        @Environment(\.isEnabled) private var isEnabled
        let isDragging: Bool

        func makeBody(configuration: Configuration) -> some View {
            let dimmed = !isDragging && (!isEnabled || configuration.isPressed)
            configuration.label.opacity(dimmed ? 0.5 : 1)
        }
    }
}

private struct SubpostSheetScrollTelemetryModifier: ViewModifier {
    @Environment(\.subpostSheetScrollTelemetryAction) private var action

    @ViewBuilder
    func body(content: Content) -> some View {
        // A short list stays still while the sheet follows the finger. Read
        // the true scroll origin so overscroll can never move the baseline.
        if #available(iOS 18.0, *) {
            content
                .scrollBounceBehavior(.basedOnSize, axes: .vertical)
                .onScrollGeometryChange(for: Bool.self) { geometry in
                    geometry.contentOffset.y + geometry.contentInsets.top <= 1
                } action: { _, atTop in
                    action.onAtTopChange(atTop)
                }
        } else if #available(iOS 17.0, *) {
            content
                .scrollBounceBehavior(.basedOnSize, axes: .vertical)
                .legacyScrollTelemetry { action.onAtTopChange($0.distanceFromTop <= 1) }
        } else {
            // iOS 16 relies on the scroll view's own pan to dismiss.
            content.legacyScrollTelemetry(onPanChange: action.onPanChange) {
                action.onAtTopChange($0.distanceFromTop <= 1)
            }
        }
    }
}

extension View {
    func subpostSheetScrollTelemetry() -> some View {
        modifier(SubpostSheetScrollTelemetryModifier())
    }
}

struct SubpostSheetDismissButton: View {
    @Environment(\.subpostSheetDismissAction) private var dismissAction

    var body: some View {
        Button("完成") {
            dismissAction()
        }
        .accessibilityHint("关闭楼中楼并返回帖子")
    }
}

/// Owns the complete interactive motion inside the transparent system sheet.
///
/// The system presentation controller remains stationary throughout the drag.
/// Only this SwiftUI surface follows the finger, so UIKit cannot relayout the
/// moving layer behind our back. Completion has one owner: `onDismiss` clears
/// the SwiftUI sheet item after the surface is already offscreen.
struct SubpostSheetInteractiveDismissSurface<Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    var isEnabled = true
    let onDismiss: () -> Void
    private let content: Content

    @State private var phase = SubpostSheetDismissPhase.idle
    @State private var verticalOffset: CGFloat = 0
    @State private var rejectedCurrentGesture = false
    @State private var activeDismissAxis: SubpostSheetDismissAxis?
    @State private var isContentAtTop = true
    @State private var legacyPullDownStartedAtTop = false
    @State private var legacyPullDownRejected = false
    @State private var sheetAnimation = SubpostSheetAnimation()
    @GestureState private var dismissGestureIsActive = false

    init(
        isEnabled: Bool = true,
        onDismiss: @escaping () -> Void,
        @ViewBuilder content: () -> Content
    ) {
        self.isEnabled = isEnabled
        self.onDismiss = onDismiss
        self.content = content()
    }

    var body: some View {
        GeometryReader { proxy in
            let containerSize = proxy.size

            content
                // A short drag can end on a user link as the row follows the
                // finger. Suppress taps until that gesture has settled.
                .disabled(phase != .idle)
                .frame(
                    width: containerSize.width,
                    height: containerSize.height
                )
                .background(Color(uiColor: .systemBackground))
                .clipShape(
                    UnevenRoundedRectangle(
                        topLeadingRadius: 24,
                        topTrailingRadius: 24
                    )
                )
                .accessibilityIdentifier("subpost-sheet-surface")
                .contentShape(Rectangle())
                .offset(y: verticalOffset)
                .modifier(
                    SubpostLegacyAnimationCompletionObserver(
                        observedValue: verticalOffset,
                        targetValue: sheetAnimation.observedTarget,
                        generation: sheetAnimation.generation,
                        completion: { completeAnimation(generation: $0) }
                    )
                )
                .environment(
                    \.subpostSheetDismissAction,
                    SubpostSheetDismissAction {
                        finishDismissal(containerHeight: containerSize.height)
                    }
                )
                .environment(
                    \.subpostSheetScrollTelemetryAction,
                    SubpostSheetScrollTelemetryAction(
                        isDragging: dismissGestureIsActive,
                        onAtTopChange: { isContentAtTop = $0 },
                        onPanChange: { event in
                            handleLegacyScrollPan(
                                event,
                                containerSize: containerSize
                            )
                        }
                    )
                )
                .simultaneousGesture(
                    dismissGesture(containerSize: containerSize),
                    isEnabled: isEnabled && phase != .dismissing
                )
                .accessibilityAction(named: "关闭楼中楼") {
                    finishDismissal(containerHeight: containerSize.height)
                }
                .compatibleOnChange(of: containerSize) { previousSize, newSize in
                    guard previousSize != newSize else { return }
                    if phase == .dismissing {
                        guard sheetAnimation.pending == .dismiss else { return }
                        // Rotation during the short completion animation must
                        // never make an already-hidden surface visible again.
                        let targetOffset = max(verticalOffset, newSize.height + 32)
                        if #available(iOS 17.0, *) {
                            verticalOffset = targetOffset
                        } else {
                            animate(
                                to: targetOffset,
                                with: .easeIn(duration: reduceMotion ? 0.12 : 0.24),
                                completion: .dismiss
                            )
                        }
                    } else {
                        cancelInterruptedGesture()
                    }
                }
        }
        // The transparent system sheet stops its proposed content height above
        // the bottom container safe area. Extend the complete moving surface,
        // rather than a stationary background, so the safe-area strip stays
        // white at rest and still moves away with the interactive dismissal.
        .ignoresSafeArea(.container, edges: .bottom)
        .background(Color.clear)
        .background {
            SubpostSheetTransparentHostInstaller()
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
        }
        // SwiftUI can move the entire surface offscreen without delivering
        // its completion. Allow both 0.22–0.24s animations ample time first.
        .task(id: sheetAnimation.pendingGeneration) { [sheetAnimation] in
            guard sheetAnimation.pending != nil else { return }
            do {
                try await Task.sleep(nanoseconds: 600_000_000)
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            completeAnimation(generation: sheetAnimation.generation)
        }
        .compatibleOnChange(of: isEnabled) { _, enabled in
            guard enabled == false, phase == .tracking else { return }
            restore()
        }
        .compatibleOnChange(of: scenePhase) { _, newPhase in
            guard newPhase != .active else { return }
            cancelInterruptedGesture()
        }
        .compatibleOnChange(of: dismissGestureIsActive) { wasActive, isActive in
            guard wasActive, isActive == false else { return }
            // GestureState resets even when the system cancels the gesture and
            // omits `onEnded`. Defer one main-actor turn so a normal `onEnded`
            // can choose dismiss/restore first.
            Task { @MainActor in
                await Task.yield()
                guard dismissGestureIsActive == false else { return }
                if phase == .tracking {
                    restore()
                } else if phase == .idle, rejectedCurrentGesture {
                    // A vertical/leftward gesture can be rejected before the
                    // phase enters tracking. If the system cancels it without
                    // `onEnded`, clear that rejection as well.
                    rejectedCurrentGesture = false
                    verticalOffset = 0
                }
            }
        }
        .onDisappear {
            cancelInterruptedGesture()
        }
    }

    private func dismissGesture(containerSize: CGSize) -> some Gesture {
        DragGesture(
            minimumDistance: SubpostRightSwipeDismissPolicy.minimumTrackingDistance,
            // Keep translation independent of the moving sheet's offset.
            coordinateSpace: .global
        )
        .updating($dismissGestureIsActive) { _, isActive, _ in
            isActive = true
        }
        .onChanged { value in
            handleDragChanged(
                translation: value.translation,
                containerHeight: containerSize.height
            )
        }
        .onEnded { value in
            handleDragEnded(
                translation: value.translation,
                predictedTranslation: value.predictedEndTranslation,
                containerSize: containerSize
            )
        }
    }

    private func handleDragChanged(
        translation: CGSize,
        containerHeight: CGFloat
    ) {
        guard isEnabled,
              phase != .dismissing,
              phase != .restoring,
              rejectedCurrentGesture == false else {
            return
        }

        if phase == .idle {
            if SubpostRightSwipeDismissPolicy.shouldBegin(translation: translation) {
                activeDismissAxis = .rightSwipe
            } else if SubpostPullDownDismissPolicy.shouldBegin(
                translation: translation,
                isContentAtTop: isContentAtTop
            ) {
                activeDismissAxis = .pullDown
            } else {
                rejectedCurrentGesture = true
                return
            }
            phase = .tracking
        }

        guard phase == .tracking else { return }
        switch activeDismissAxis {
        case .rightSwipe:
            verticalOffset = SubpostRightSwipeDismissPolicy.verticalOffset(
                translationX: translation.width,
                containerHeight: containerHeight
            )
        case .pullDown:
            // The sheet already follows the system's pan. Translating its
            // embedded scroll view as well can leave an offset after cancel.
            if #available(iOS 17.0, *) { return }
            verticalOffset = SubpostPullDownDismissPolicy.verticalOffset(
                translationY: translation.height,
                containerHeight: containerHeight
            )
        case nil:
            verticalOffset = 0
        }
    }

    private func handleDragEnded(
        translation: CGSize,
        predictedTranslation: CGSize,
        containerSize: CGSize
    ) {
        defer {
            rejectedCurrentGesture = false
            activeDismissAxis = nil
        }
        guard phase == .tracking else {
            if phase == .idle {
                verticalOffset = 0
            }
            return
        }

        let shouldDismiss: Bool
        switch activeDismissAxis {
        case .rightSwipe:
            shouldDismiss = SubpostRightSwipeDismissPolicy.shouldFinish(
                translationX: translation.width,
                predictedTranslationX: predictedTranslation.width,
                containerWidth: containerSize.width
            )
        case .pullDown:
            shouldDismiss = SubpostPullDownDismissPolicy.shouldFinish(
                translationY: translation.height,
                predictedTranslationY: predictedTranslation.height,
                containerHeight: containerSize.height
            )
        case nil:
            shouldDismiss = false
        }
        if shouldDismiss {
            finishDismissal(containerHeight: containerSize.height)
        } else {
            restore()
        }
    }

    private func handleLegacyScrollPan(
        _ event: LegacyScrollPanEvent,
        containerSize: CGSize
    ) {
        if #available(iOS 17.0, *) { return }

        switch event.state {
        case .began:
            legacyPullDownStartedAtTop = isContentAtTop
            legacyPullDownRejected = false
        case .changed:
            guard isEnabled,
                  phase != .dismissing,
                  phase != .restoring,
                  legacyPullDownRejected == false else {
                return
            }
            if phase == .idle {
                let distance = hypot(event.translation.width, event.translation.height)
                guard distance >= SubpostRightSwipeDismissPolicy.minimumTrackingDistance else {
                    return
                }
                guard SubpostPullDownDismissPolicy.shouldBegin(
                    translation: event.translation,
                    isContentAtTop: legacyPullDownStartedAtTop
                ) else {
                    legacyPullDownRejected = true
                    return
                }
                activeDismissAxis = .pullDown
                phase = .tracking
            }
            guard phase == .tracking, activeDismissAxis == .pullDown else { return }
            verticalOffset = SubpostPullDownDismissPolicy.verticalOffset(
                translationY: event.translation.height,
                containerHeight: containerSize.height
            )
        case .ended:
            defer { resetLegacyPullDownGesture() }
            guard phase == .tracking, activeDismissAxis == .pullDown else { return }
            if SubpostPullDownDismissPolicy.shouldFinish(
                translationY: event.translation.height,
                predictedTranslationY: event.translation.height,
                containerHeight: containerSize.height
            ) {
                finishDismissal(containerHeight: containerSize.height)
            } else {
                restore()
            }
        case .cancelled, .failed:
            defer { resetLegacyPullDownGesture() }
            if phase == .tracking, activeDismissAxis == .pullDown {
                restore()
            }
        case .possible:
            break
        @unknown default:
            defer { resetLegacyPullDownGesture() }
            if phase == .tracking, activeDismissAxis == .pullDown {
                restore()
            }
        }
    }

    private func resetLegacyPullDownGesture() {
        legacyPullDownStartedAtTop = false
        legacyPullDownRejected = false
    }

    private func finishDismissal(containerHeight: CGFloat) {
        guard phase != .dismissing else { return }
        phase = .dismissing

        let targetOffset = max(containerHeight + 32, 1)
        // A short, fast full-height slide can be as disorienting as a long one.
        // Keep the interactive drag, then finish without extra travel.
        if reduceMotion {
            sheetAnimation.cancel()
            verticalOffset = targetOffset
            onDismiss()
            return
        }
        animate(to: targetOffset, with: .easeIn(duration: 0.24), completion: .dismiss)
    }

    private func restore() {
        guard phase != .dismissing else { return }
        phase = .restoring
        rejectedCurrentGesture = false

        if reduceMotion {
            sheetAnimation.cancel()
            verticalOffset = 0
            activeDismissAxis = nil
            phase = .idle
            return
        }
        animate(to: 0, with: .spring(duration: 0.22, bounce: 0.08), completion: .restore)
    }

    private func animate(
        to target: CGFloat,
        with animation: Animation,
        completion: SubpostSheetAnimation.Completion
    ) {
        if #available(iOS 17.0, *) {
            let generation = sheetAnimation.begin(completion)
            withAnimation(animation, completionCriteria: .logicallyComplete) {
                verticalOffset = target
            } completion: {
                completeAnimation(generation: generation)
            }
        } else {
            _ = sheetAnimation.begin(completion, observing: target)
            withAnimation(animation) {
                verticalOffset = target
            }
        }
    }

    private func completeAnimation(generation: UInt) {
        guard let completion = sheetAnimation.take(generation: generation) else { return }
        switch completion {
        case .dismiss:
            guard phase == .dismissing else { return }
            onDismiss()
        case .restore:
            guard phase == .restoring else { return }
            activeDismissAxis = nil
            phase = .idle
        }
    }

    /// SwiftUI's `DragGesture` does not expose UIKit's cancelled/failed states.
    /// Rotation, scene deactivation, or removal of the gesture host can
    /// therefore interrupt a drag without calling `onEnded`. Reset all
    /// transient state so the next presentation never inherits a half-dragged
    /// surface or a permanently rejected gesture.
    private func cancelInterruptedGesture() {
        guard phase != .dismissing else { return }
        sheetAnimation.cancel()
        phase = .idle
        verticalOffset = 0
        rejectedCurrentGesture = false
        activeDismissAxis = nil
        resetLegacyPullDownGesture()
    }
}

/// Makes only the sheet's hosting path transparent. The presentation
/// container and its dimming view remain system-owned, while the gap above the
/// moving SwiftUI surface reveals the real thread instead of an opaque host.
private struct SubpostSheetTransparentHostInstaller: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> AttachmentController {
        AttachmentController()
    }

    func updateUIViewController(
        _ uiViewController: AttachmentController,
        context: Context
    ) {
        uiViewController.makeHostingPathTransparent()
    }

    final class AttachmentController: UIViewController {
        private var retryScheduled = false
        private var retryCount = 0
        private static let maximumRetryCount = 12

        override func loadView() {
            let view = UIView(frame: .zero)
            view.backgroundColor = .clear
            view.isUserInteractionEnabled = false
            self.view = view
        }

        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            retryCount = 0
            makeHostingPathTransparent()
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            retryCount = 0
            makeHostingPathTransparent()
        }

        func makeHostingPathTransparent() {
            guard let presentedView = presentedSurface(containing: self) else {
                scheduleRetry()
                return
            }
            guard view === presentedView || view.isDescendant(of: presentedView) else {
                scheduleRetry()
                return
            }

            retryScheduled = false
            retryCount = 0
            var candidate: UIView? = view
            while let current = candidate {
                current.backgroundColor = .clear
                current.layer.backgroundColor = UIColor.clear.cgColor
                current.isOpaque = false
                current.layer.isOpaque = false
                if current === presentedView {
                    break
                }
                candidate = current.superview
            }
        }

        private func scheduleRetry() {
            guard retryScheduled == false,
                  retryCount < Self.maximumRetryCount else {
                return
            }
            retryScheduled = true
            retryCount += 1
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.retryScheduled = false
                self.makeHostingPathTransparent()
            }
        }

        private func presentedSurface(
            containing controller: UIViewController
        ) -> UIView? {
            var ancestor: UIViewController? = controller
            while let current = ancestor {
                if current.presentingViewController != nil,
                   let presentedView = current.presentationController?.presentedView {
                    return presentedView
                }
                ancestor = current.parent
            }

            var candidate = controller.view.window?.rootViewController
            while let presented = candidate?.presentedViewController {
                if controller.view.isDescendant(of: presented.view),
                   let presentedView = presented.presentationController?.presentedView {
                    return presentedView
                }
                candidate = presented
            }
            return nil
        }
    }
}

enum SubpostRightSwipeDismissPolicy {
    static let minimumTrackingDistance: CGFloat = 8
    static let horizontalDominance: CGFloat = 1.2
    static let completionProgress: CGFloat = 0.28
    static let completionDistance: CGFloat = 110
    static let predictedCompletionDistance: CGFloat = 220
    static let predictionDuration: CGFloat = 0.18
    static let maximumInteractiveOffsetFraction: CGFloat = 0.72

    static func shouldBegin(translation: CGSize) -> Bool {
        translation.width > 0
            && translation.width > abs(translation.height) * horizontalDominance
    }

    static func verticalOffset(translationX: CGFloat, containerHeight: CGFloat) -> CGFloat {
        guard containerHeight > 0 else { return 0 }
        return min(max(translationX, 0), containerHeight * maximumInteractiveOffsetFraction)
    }

    static func predictedTranslation(translationX: CGFloat, velocityX: CGFloat) -> CGFloat {
        max(translationX + velocityX * predictionDuration, 0)
    }

    static func shouldFinish(
        translationX: CGFloat,
        predictedTranslationX: CGFloat,
        containerWidth: CGFloat
    ) -> Bool {
        guard containerWidth > 0 else { return false }
        return translationX >= completionDistance
            || translationX / containerWidth >= completionProgress
            || predictedTranslationX >= predictedCompletionDistance
    }
}

enum SubpostPullDownDismissPolicy {
    static let verticalDominance: CGFloat = 1.15
    static let completionProgress: CGFloat = 0.18
    static let completionDistance: CGFloat = 120
    static let predictedCompletionDistance: CGFloat = 240
    static let maximumInteractiveOffsetFraction: CGFloat = 0.72

    static func shouldBegin(translation: CGSize, isContentAtTop: Bool) -> Bool {
        isContentAtTop
            && translation.height > 0
            && translation.height > abs(translation.width) * verticalDominance
    }

    static func verticalOffset(translationY: CGFloat, containerHeight: CGFloat) -> CGFloat {
        guard containerHeight > 0 else { return 0 }
        return min(max(translationY, 0), containerHeight * maximumInteractiveOffsetFraction)
    }

    static func shouldFinish(
        translationY: CGFloat,
        predictedTranslationY: CGFloat,
        containerHeight: CGFloat
    ) -> Bool {
        guard containerHeight > 0 else { return false }
        return translationY >= completionDistance
            || translationY / containerHeight >= completionProgress
            || predictedTranslationY >= predictedCompletionDistance
    }
}
