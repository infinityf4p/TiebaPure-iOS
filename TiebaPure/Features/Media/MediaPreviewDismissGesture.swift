import UIKit

/// Pan translation starts after recognition and can omit different portions of
/// identical swipes. Use it for smooth tracking, then measure touch-down to
/// lift-off in the stationary container for the final decision.
final class MediaPreviewDismissPanGestureRecognizer: UIPanGestureRecognizer {
    private var origin: CGPoint?
    private var displacement: CGPoint?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        if origin == nil, let view {
            origin = touches.first?.location(in: view)
        }
        super.touchesBegan(touches, with: event)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        if let view, let origin, let end = touches.first?.location(in: view) {
            displacement = CGPoint(x: end.x - origin.x, y: end.y - origin.y)
        }
        super.touchesEnded(touches, with: event)
    }

    override func reset() {
        origin = nil
        displacement = nil
        super.reset()
    }

    var previewTranslation: CGPoint {
        displacement ?? translation(in: view)
    }
}

enum MediaPreviewDismissAxis: Equatable {
    case horizontalRight
    case vertical
}

enum MediaPreviewDismissGesturePolicy {
    private static let horizontalPagingDominance: CGFloat = 1.15
    // Keep an ordinary one-handed stroke sufficient even on a tablet.
    private static let maximumDismissDistance: CGFloat = 150

    static func axis(
        velocity: CGPoint,
        allowsRightSwipe: Bool = true,
        isZoomed: Bool = false
    ) -> MediaPreviewDismissAxis? {
        guard isZoomed == false else { return nil }
        let horizontalSpeed = abs(velocity.x)
        let verticalSpeed = abs(velocity.y)
        if horizontalSpeed > verticalSpeed * horizontalPagingDominance {
            return allowsRightSwipe && velocity.x > 0 ? .horizontalRight : nil
        }
        return verticalSpeed > 0 ? .vertical : nil
    }

    static func adjustedTranslation(
        _ translation: CGPoint,
        for axis: MediaPreviewDismissAxis
    ) -> CGPoint {
        switch axis {
        case .horizontalRight:
            return CGPoint(x: max(translation.x, 0), y: translation.y)
        case .vertical:
            return translation
        }
    }

    static func shouldDismiss(
        translation: CGPoint,
        velocity: CGPoint,
        axis: MediaPreviewDismissAxis,
        viewportSize: CGSize
    ) -> Bool {
        switch axis {
        case .horizontalRight:
            let distanceThreshold = min(max(viewportSize.width * 0.24, 88), maximumDismissDistance)
            return translation.x >= distanceThreshold
                || (translation.x >= 44 && velocity.x >= 900)
        case .vertical:
            let distanceThreshold = min(max(viewportSize.height * 0.18, 120), maximumDismissDistance)
            let flickContinuesDrag = translation.y.sign == velocity.y.sign
            return abs(translation.y) >= distanceThreshold
                || (flickContinuesDrag && abs(translation.y) >= 60 && abs(velocity.y) >= 1_000)
        }
    }

    static func backgroundOpacity(
        translation: CGPoint,
        viewportSize: CGSize
    ) -> CGFloat {
        let diagonal = hypot(translation.x, translation.y)
        let reference = max(min(viewportSize.width, viewportSize.height) * 0.65, 1)
        return max(0.28, 1 - min(diagonal / reference, 1) * 0.72)
    }
}
