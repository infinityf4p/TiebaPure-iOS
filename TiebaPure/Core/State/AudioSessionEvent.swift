import AVFoundation

enum AudioSessionEvent {
    enum Interruption: Sendable {
        case began(AVAudioSession.InterruptionReason?)
        case ended(shouldResume: Bool)
    }

    static func interruption(from notification: Notification) -> Interruption? {
        let info = notification.userInfo
        guard let rawValue = (info?[AVAudioSessionInterruptionTypeKey] as? NSNumber)?.uintValue,
              let type = AVAudioSession.InterruptionType(rawValue: rawValue) else { return nil }
        switch type {
        case .began:
            let reason = (info?[AVAudioSessionInterruptionReasonKey] as? NSNumber)?.uintValue
            return .began(reason.flatMap(AVAudioSession.InterruptionReason.init(rawValue:)))
        case .ended:
            let options = (info?[AVAudioSessionInterruptionOptionKey] as? NSNumber)?.uintValue ?? 0
            return .ended(shouldResume: AVAudioSession.InterruptionOptions(rawValue: options).contains(.shouldResume))
        @unknown default:
            return nil
        }
    }

    static func routeChange(from notification: Notification) -> AVAudioSession.RouteChangeReason? {
        let reason = (notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? NSNumber)?.uintValue
        return reason.flatMap(AVAudioSession.RouteChangeReason.init(rawValue:))
    }
}
