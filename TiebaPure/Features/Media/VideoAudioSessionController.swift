import AVFoundation

/// Serializes the hardware session, including handoffs, restoration and retries.
/// Coordinator methods don't suspend in the middle of a lease transaction.
@globalActor
actor AudioSessionActor {
    static let shared = AudioSessionActor()
}

struct MediaAudioSessionConfiguration: Equatable, Sendable {
    let category: AVAudioSession.Category
    let mode: AVAudioSession.Mode
    let options: AVAudioSession.CategoryOptions

    static let moviePlayback = MediaAudioSessionConfiguration(
        category: .playback,
        mode: .moviePlayback,
        options: []
    )

    static let voicePlayback = MediaAudioSessionConfiguration(
        category: .playback,
        mode: .spokenAudio,
        options: []
    )
}

enum MediaAudioSessionOwner: Equatable, Sendable {
    case video
    case voice
}

struct MediaAudioSessionLease: Equatable, Sendable {
    fileprivate let token: UUID
    let owner: MediaAudioSessionOwner
}

@AudioSessionActor
protocol MediaAudioSessionBackend: AnyObject {
    var configuration: MediaAudioSessionConfiguration { get }

    func setConfiguration(_ configuration: MediaAudioSessionConfiguration) throws
    func setActive(_ active: Bool, options: AVAudioSession.SetActiveOptions) throws
}

@AudioSessionActor
final class SystemMediaAudioSessionBackend: MediaAudioSessionBackend {
    private let session: AVAudioSession

    init(session: AVAudioSession = .sharedInstance()) {
        self.session = session
    }

    var configuration: MediaAudioSessionConfiguration {
        MediaAudioSessionConfiguration(
            category: session.category,
            mode: session.mode,
            options: session.categoryOptions
        )
    }

    func setConfiguration(_ configuration: MediaAudioSessionConfiguration) throws {
        try session.setCategory(
            configuration.category,
            mode: configuration.mode,
            options: configuration.options
        )
    }

    func setActive(_ active: Bool, options: AVAudioSession.SetActiveOptions) throws {
        try session.setActive(active, options: options)
    }
}

@AudioSessionActor
final class MediaAudioSessionCoordinator {
    static let shared = MediaAudioSessionCoordinator()

    private let backend: any MediaAudioSessionBackend
    private let releaseRetryDelays: [UInt64]
    private var baselineConfiguration: MediaAudioSessionConfiguration?
    private var currentLease: MediaAudioSessionLease?
    private var currentConfiguration: MediaAudioSessionConfiguration?
    private var releaseRetryTask: Task<Void, Never>?

    init(
        backend: (any MediaAudioSessionBackend)? = nil,
        releaseRetryDelays: [UInt64] = [100_000_000, 300_000_000, 900_000_000]
    ) {
        self.backend = backend ?? SystemMediaAudioSessionBackend()
        self.releaseRetryDelays = releaseRetryDelays
    }

    func acquire(
        owner: MediaAudioSessionOwner,
        configuration: MediaAudioSessionConfiguration
    ) throws -> MediaAudioSessionLease {
        cancelReleaseRetry()
        let nextLease = MediaAudioSessionLease(token: UUID(), owner: owner)

        if let currentLease,
           currentLease.owner == owner,
           currentConfiguration == configuration {
            do {
                try backend.setConfiguration(configuration)
                try backend.setActive(true, options: [])
                self.currentLease = nextLease
                return nextLease
            } catch {
                scheduleReleaseRetry(for: currentLease)
                throw error
            }
        }

        if baselineConfiguration == nil {
            baselineConfiguration = backend.configuration
        }

        if let previousLease = currentLease,
           let previousConfiguration = currentConfiguration {
            do {
                try backend.setActive(false, options: .notifyOthersOnDeactivation)
                try backend.setConfiguration(configuration)
                try backend.setActive(true, options: [])
                currentLease = nextLease
                currentConfiguration = configuration
                return nextLease
            } catch {
                let handoffError = error
                var restoredPreviousOwner = true
                do {
                    try backend.setConfiguration(previousConfiguration)
                } catch {
                    restoredPreviousOwner = false
                }
                do {
                    try backend.setActive(true, options: [])
                } catch {
                    restoredPreviousOwner = false
                }
                if restoredPreviousOwner == false {
                    scheduleReleaseRetry(for: previousLease)
                }
                throw handoffError
            }
        }

        do {
            try backend.setConfiguration(configuration)
            try backend.setActive(true, options: [])
            currentLease = nextLease
            currentConfiguration = configuration
            return nextLease
        } catch {
            let activationError = error
            currentLease = nextLease
            currentConfiguration = configuration
            if restoreBaseline(for: nextLease) == false {
                scheduleReleaseRetry(for: nextLease)
            }
            throw activationError
        }
    }

    func release(_ lease: MediaAudioSessionLease) -> Bool {
        guard isCurrent(lease) else { return true }
        cancelReleaseRetry()
        guard restoreBaseline(for: lease) else {
            scheduleReleaseRetry(for: lease)
            return false
        }
        return true
    }

    func isCurrent(_ lease: MediaAudioSessionLease) -> Bool {
        currentLease == lease
    }

    private func restoreBaseline(for lease: MediaAudioSessionLease) -> Bool {
        guard isCurrent(lease), let baselineConfiguration else { return true }
        do {
            try backend.setActive(false, options: .notifyOthersOnDeactivation)
        } catch {
            return false
        }
        do {
            try backend.setConfiguration(baselineConfiguration)
        } catch {
            return false
        }
        currentLease = nil
        currentConfiguration = nil
        self.baselineConfiguration = nil
        return true
    }

    private func scheduleReleaseRetry(for lease: MediaAudioSessionLease) {
        guard isCurrent(lease),
              releaseRetryTask == nil,
              releaseRetryDelays.isEmpty == false else {
            return
        }
        releaseRetryTask = Task { @AudioSessionActor [self] in
            for delay in releaseRetryDelays {
                do {
                    try await Task.sleep(nanoseconds: delay)
                } catch {
                    // Cancellation already detached this retry from the coordinator.
                    return
                }
                guard !Task.isCancelled else { return }
                guard isCurrent(lease) else {
                    releaseRetryTask = nil
                    return
                }
                if restoreBaseline(for: lease) {
                    releaseRetryTask = nil
                    return
                }
            }
            releaseRetryTask = nil
        }
    }

    private func cancelReleaseRetry() {
        releaseRetryTask?.cancel()
        releaseRetryTask = nil
    }
}

@AudioSessionActor
final class MediaAudioSessionHandle {
    private let owner: MediaAudioSessionOwner
    private let coordinator: MediaAudioSessionCoordinator?
    private var lease: MediaAudioSessionLease?
    private var wantsPlayback = false

    nonisolated init(owner: MediaAudioSessionOwner, coordinator: MediaAudioSessionCoordinator? = nil) {
        self.owner = owner
        self.coordinator = coordinator
    }

    private var sessions: MediaAudioSessionCoordinator {
        coordinator ?? MediaAudioSessionCoordinator.shared
    }

    var hasActiveLease: Bool {
        guard wantsPlayback, let lease else { return false }
        return sessions.isCurrent(lease)
    }

    func activate() throws {
        if owner == .video, hasActiveLease { return }
        lease = try sessions.acquire(
            owner: owner,
            configuration: owner == .video ? .moviePlayback : .voicePlayback
        )
        wantsPlayback = true
    }

    func relinquishIfTransferred() {
        if let lease, !sessions.isCurrent(lease) { self.lease = nil }
    }

    @discardableResult
    func release() -> Bool {
        wantsPlayback = false
        guard let lease else { return true }
        guard sessions.release(lease) else { return false }
        self.lease = nil
        return true
    }
}

// A system category change or activation can block for a route negotiation.
// Submit complete lease transactions in playback order off the UI actor.
// A close or handoff during activation must run after that activation.
@MainActor
enum AudioSessionCommands {
    private static var last: Task<Void, Never>?

    static func submit<Value: Sendable>(
        _ change: @escaping @AudioSessionActor @Sendable () throws -> Value,
        completion: @escaping @MainActor (Result<Value, Error>) -> Void
    ) {
        let predecessor = last
        last = Task {
            await predecessor?.value
            do {
                completion(.success(try await change()))
            } catch {
                completion(.failure(error))
            }
        }
    }
}

@MainActor
final class VideoAudioSessionLifecycle {
    private let session: MediaAudioSessionHandle
    private var request: UUID?
    private(set) var hasActiveLease = false
    enum ActivationError: Error { case voiceReleaseFailed }

    init(session: MediaAudioSessionHandle = MediaAudioSessionHandle(owner: .video)) {
        self.session = session
    }

    func activate(
        afterReleasingVoice releaseVoice: (@escaping (Bool) -> Void) -> Void,
        completion: @escaping (Result<Void, Error>) -> Void
    ) {
        guard !hasActiveLease else { return completion(.success(())) }
        guard request == nil else { return }
        let id = UUID()
        request = id
        releaseVoice { [weak self] released in
            guard let self, self.request == id else { return }
            guard released else {
                self.request = nil
                completion(.failure(ActivationError.voiceReleaseFailed))
                return
            }
            self.requestActivation(id: id, completion: completion)
        }
    }

    private func requestActivation(id: UUID, completion: @escaping (Result<Void, Error>) -> Void) {
        AudioSessionCommands.submit({ [session] in try session.activate() }) { [weak self, session] result in
            guard let self else {
                AudioSessionCommands.submit({ session.release() }) { _ in }
                return
            }
            guard self.request == id else { return }
            self.request = nil
            if case .success = result { self.hasActiveLease = true }
            completion(result)
        }
    }

    func deactivate() {
        guard request != nil || hasActiveLease else { return }
        request = nil
        hasActiveLease = false
        AudioSessionCommands.submit({ [session] in session.release() }) { _ in }
    }
}

enum VideoAudioSessionPlaybackPolicy {
    static func requiresActiveSession(for status: AVPlayer.TimeControlStatus) -> Bool {
        switch status {
        case .playing, .waitingToPlayAtSpecifiedRate:
            return true
        case .paused:
            return false
        @unknown default:
            return false
        }
    }

    static func shouldPauseForRouteChange(_ reason: AVAudioSession.RouteChangeReason) -> Bool {
        reason == .oldDeviceUnavailable
    }
}
