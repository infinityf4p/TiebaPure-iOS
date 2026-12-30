import AVFoundation
import Combine
import Foundation
import UIKit

extension Notification.Name {
    static let tiebaVoicePlaybackWillStart = Notification.Name(
        "dev.infinityf4p.tiebapure.voicePlaybackWillStart"
    )
}

enum VoicePlaybackPhase: String, Equatable, Sendable {
    case idle
    case loading
    case playing
    case paused
    case completed
    case failed
}

struct VoicePlaybackState: Equatable, Sendable {
    let key: String?
    let phase: VoicePlaybackPhase
    let loadProgress: Double?
    let currentTime: TimeInterval
    let duration: TimeInterval
    let errorMessage: String?

    static let idle = VoicePlaybackState(
        key: nil,
        phase: .idle,
        loadProgress: nil,
        currentTime: 0,
        duration: 0,
        errorMessage: nil
    )

    static func loading(key: String, progress: Double?) -> VoicePlaybackState {
        VoicePlaybackState(
            key: key,
            phase: .loading,
            loadProgress: progress,
            currentTime: 0,
            duration: 0,
            errorMessage: nil
        )
    }

    static func playback(
        key: String,
        phase: VoicePlaybackPhase,
        currentTime: TimeInterval,
        duration: TimeInterval
    ) -> VoicePlaybackState {
        VoicePlaybackState(
            key: key,
            phase: phase,
            loadProgress: nil,
            currentTime: currentTime,
            duration: duration,
            errorMessage: nil
        )
    }

    static func failed(key: String?, message: String) -> VoicePlaybackState {
        VoicePlaybackState(
            key: key,
            phase: .failed,
            loadProgress: nil,
            currentTime: 0,
            duration: 0,
            errorMessage: message
        )
    }

    var playbackProgress: Double {
        guard duration > 0, currentTime.isFinite, duration.isFinite else { return 0 }
        return min(max(currentTime / duration, 0), 1)
    }
}

@MainActor
protocol VoiceAudioPlayer: AnyObject {
    var currentTime: TimeInterval { get set }
    var duration: TimeInterval { get }
    var onCompletion: ((Bool) -> Void)? { get set }

    func play(completion: @escaping (Result<Void, Error>) -> Void)
    func updateTime() async
    func pause()
    func stop()
}

@MainActor
protocol VoiceAudioPlayerCreating {
    func makePlayer(data: Data) throws -> any VoiceAudioPlayer
}

@MainActor
protocol VoiceAudioSessionControlling {
    func activate(completion: @escaping (Result<Void, Error>) -> Void)
    func deactivate(completion: @escaping (Bool) -> Void)
    func relinquish()
}

enum VoicePlaybackEngineError: Error, Equatable, LocalizedError {
    case invalidAudioData
    case unableToStartPlayback

    var errorDescription: String? {
        switch self {
        case .invalidAudioData:
            return "无法解析语音内容"
        case .unableToStartPlayback:
            return "语音播放失败"
        }
    }
}

@MainActor
final class SystemVoiceAudioPlayerFactory: VoiceAudioPlayerCreating {
    func makePlayer(data: Data) throws -> any VoiceAudioPlayer {
        try SystemVoiceAudioPlayer(data: data)
    }
}

@MainActor
private final class SystemVoiceAudioPlayer: NSObject, VoiceAudioPlayer, AVAudioPlayerDelegate {
    // AVAudioPlayer can activate the session implicitly from both prepareToPlay
    // and play. Its callbacks carry only the result back to the UI.
    @AudioSessionActor
    private final class Output {
        private let data: Data
        private var player: AVAudioPlayer?

        nonisolated init(data: Data) {
            self.data = data
        }

        func start(delegate: SystemVoiceAudioPlayer) throws -> (TimeInterval, TimeInterval) {
            if player == nil {
                do {
                    player = try AVAudioPlayer(data: data)
                } catch {
                    throw VoicePlaybackEngineError.invalidAudioData
                }
                player?.delegate = delegate
            }
            guard let player, player.play() else { throw VoicePlaybackEngineError.unableToStartPlayback }
            return (player.currentTime, player.duration)
        }

        var time: TimeInterval { player?.currentTime ?? 0 }
        func seek(to time: TimeInterval) { player?.currentTime = time }
        func pause() { player?.pause() }
        func stop() {
            player?.delegate = nil
            player?.stop()
            player = nil
        }
    }

    private let output: Output
    private var position: TimeInterval = 0
    private(set) var duration: TimeInterval = 0
    var onCompletion: ((Bool) -> Void)?

    var currentTime: TimeInterval {
        get { position }
        set {
            position = newValue
            AudioSessionCommands.submit({ [output] in output.seek(to: newValue) }) { _ in }
        }
    }

    init(data: Data) throws {
        guard !data.isEmpty else { throw VoicePlaybackEngineError.invalidAudioData }
        output = Output(data: data)
        super.init()
    }

    func play(completion: @escaping (Result<Void, Error>) -> Void) {
        AudioSessionCommands.submit({ [self, output] in try output.start(delegate: self) }) { [self] result in
            completion(result.map { time, duration in
                position = time
                self.duration = duration
            })
        }
    }

    func updateTime() async {
        let value = await output.time
        if !Task.isCancelled { position = value }
    }

    func pause() {
        AudioSessionCommands.submit({ [output] in output.pause() }) { _ in }
    }

    func stop() {
        AudioSessionCommands.submit({ [output] in output.stop() }) { _ in }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor [weak self] in
            self?.onCompletion?(flag)
        }
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        Task { @MainActor [weak self] in
            self?.onCompletion?(false)
        }
    }
}

@MainActor
final class SystemVoiceAudioSessionController: VoiceAudioSessionControlling {
    private let session = MediaAudioSessionHandle(owner: .voice)

    func activate(completion: @escaping (Result<Void, Error>) -> Void) {
        AudioSessionCommands.submit({ [session] in try session.activate() }, completion: completion)
    }

    func relinquish() {
        AudioSessionCommands.submit({ [session] in session.relinquishIfTransferred() }) { _ in }
    }

    func deactivate(completion: @escaping (Bool) -> Void) {
        AudioSessionCommands.submit({ [session] in session.release() }) { result in
            completion((try? result.get()) == true)
        }
    }
}

@MainActor
final class VoicePlaybackCoordinator: ObservableObject {
    static let shared = VoicePlaybackCoordinator()

    @Published private(set) var state: VoicePlaybackState = .idle

    private let loader: any VoiceAudioLoading
    private let playerFactory: any VoiceAudioPlayerCreating
    private let audioSession: any VoiceAudioSessionControlling
    private let notificationCenter: NotificationCenter
    private var observations: [MainQueueObservation] = []
    private var loadTask: Task<Void, Never>?
    private var progressTask: Task<Void, Never>?
    private var audioSessionReleaseRetryTask: Task<Void, Never>?
    private var player: (any VoiceAudioPlayer)?
    private var generation: UInt64 = 0
    private var wasPlayingBeforeInterruption = false
    private var isAudioSessionInterrupted = false
    private var isApplicationInBackground = false
    private var ownsAudioSession = false
    private var activationPending = false
    private var audioSessionLeaseGeneration: UInt64 = 0

    init(
        loader: any VoiceAudioLoading = VoiceAudioClient.shared,
        playerFactory: (any VoiceAudioPlayerCreating)? = nil,
        audioSession: (any VoiceAudioSessionControlling)? = nil,
        notificationCenter: NotificationCenter = .default,
        observesSystemEvents: Bool = true
    ) {
        self.loader = loader
        self.playerFactory = playerFactory ?? SystemVoiceAudioPlayerFactory()
        self.audioSession = audioSession ?? SystemVoiceAudioSessionController()
        self.notificationCenter = notificationCenter
        if observesSystemEvents {
            observeSystemEvents()
        }
    }

    deinit {
        loadTask?.cancel()
        progressTask?.cancel()
        audioSessionReleaseRetryTask?.cancel()
    }

    func state(forMD5 md5: String) -> VoicePlaybackState {
        guard let key = VoiceAudioURLPolicy.normalizedMD5(md5), state.key == key else {
            return .idle
        }
        return state
    }

    func toggle(
        md5: String,
        localURL: URL? = nil,
        offlineOnly: Bool = false
    ) {
        guard let key = VoiceAudioURLPolicy.normalizedMD5(md5) else {
            cancel()
            state = .failed(key: nil, message: VoiceAudioClientError.invalidMD5.localizedDescription)
            return
        }
        if isAudioSessionInterrupted {
            if state.phase == .paused {
                guard state.key == key else { return }
                resumeCurrent(preservingPauseOnActivationFailure: true)
                return
            }
            beginLoading(key: key, localURL: localURL, offlineOnly: offlineOnly)
            return
        }

        guard state.key == key else {
            beginLoading(key: key, localURL: localURL, offlineOnly: offlineOnly)
            return
        }
        switch state.phase {
        case .idle:
            beginLoading(key: key, localURL: localURL, offlineOnly: offlineOnly)
        case .loading:
            break
        case .playing:
            pauseCurrent(deactivateSession: true)
        case .paused:
            resumeCurrent()
        case .completed:
            replayCurrent()
        case .failed:
            beginLoading(key: key, localURL: localURL, offlineOnly: offlineOnly)
        }
    }

    func retry(
        md5: String,
        localURL: URL? = nil,
        offlineOnly: Bool = false
    ) {
        guard let key = VoiceAudioURLPolicy.normalizedMD5(md5) else {
            cancel()
            state = .failed(key: nil, message: VoiceAudioClientError.invalidMD5.localizedDescription)
            return
        }
        if isAudioSessionInterrupted, state.phase == .paused { return }
        beginLoading(key: key, localURL: localURL, offlineOnly: offlineOnly)
    }

    func cancel() {
        generation &+= 1
        tearDownCurrentPlayback()
        state = .idle
    }

    func handleInterruptionBegan(reason: AVAudioSession.InterruptionReason? = nil) {
        isAudioSessionInterrupted = true
        if activationPending, state.phase != .loading { deactivateOwnedAudioSession() }
        let preventsAutomaticResume: Bool
        if #available(iOS 17.0, *) {
            preventsAutomaticResume = reason == .routeDisconnected
        } else {
            preventsAutomaticResume = false
        }
        switch state.phase {
        case .loading:
            cancel()
        case .playing:
            wasPlayingBeforeInterruption = preventsAutomaticResume == false
            pauseCurrent(deactivateSession: false, clearsInterruptionIntent: false)
        case .idle, .paused, .completed, .failed:
            break
        }
    }

    func handleInterruptionEnded(shouldResume: Bool) {
        isAudioSessionInterrupted = false
        let shouldResumePlayback = shouldResume
            && wasPlayingBeforeInterruption
            && isApplicationInBackground == false
        wasPlayingBeforeInterruption = false
        guard state.phase == .paused else { return }
        if shouldResumePlayback {
            resumeCurrent()
        } else {
            deactivateOwnedAudioSession()
        }
    }

    func handleRouteChange(reason: AVAudioSession.RouteChangeReason) {
        guard reason == .oldDeviceUnavailable else { return }
        switch state.phase {
        case .loading:
            cancel()
        case .playing:
            wasPlayingBeforeInterruption = false
            pauseCurrent(deactivateSession: true)
        case .paused:
            wasPlayingBeforeInterruption = false
            deactivateOwnedAudioSession()
        case .idle, .completed, .failed:
            deactivateOwnedAudioSession()
        }
    }

    func handleApplicationDidEnterBackground() {
        isApplicationInBackground = true
        wasPlayingBeforeInterruption = false
        switch state.phase {
        case .loading:
            cancel()
        case .playing:
            pauseCurrent(deactivateSession: true)
        case .paused:
            deactivateOwnedAudioSession()
        case .idle, .completed, .failed:
            deactivateOwnedAudioSession()
        }
    }

    func handleApplicationWillEnterForeground() {
        isApplicationInBackground = false
        wasPlayingBeforeInterruption = false
    }

    func handleVideoPlaybackWillStart(completion: @escaping (Bool) -> Void = { _ in }) {
        generation &+= 1
        stopPlayer()
        state = .idle
        deactivateOwnedAudioSession(transferring: true, completion: completion)
    }

    private func beginLoading(
        key: String,
        localURL: URL? = nil,
        offlineOnly: Bool = false
    ) {
        generation &+= 1
        let requestGeneration = generation
        tearDownCurrentPlayback()
        state = .loading(key: key, progress: nil)

        loadTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let payload: VoiceAudioPayload
                if let localURL {
                    payload = try await Task.detached(priority: .userInitiated) {
                        guard SavedThreadMediaAuthorization.shared.allows(localURL) else {
                            throw VoiceAudioClientError.invalidResponse
                        }
                        let data = try Data(
                            contentsOf: localURL,
                            options: [.mappedIfSafe, .uncached]
                        )
                        guard data.isEmpty == false,
                              data.count <= VoiceAudioClient.maximumAudioBytes else {
                            throw VoiceAudioClientError.emptyAudio
                        }
                        return VoiceAudioPayload(
                            data: data,
                            mimeType: "application/octet-stream"
                        )
                    }.value
                } else if offlineOnly {
                    throw VoiceAudioClientError.invalidResponse
                } else {
                    payload = try await loader.load(md5: key) { [weak self] progress in
                        await self?.receiveLoadProgress(
                            progress,
                            key: key,
                            generation: requestGeneration
                        )
                    }
                }
                try Task.checkCancellation()
                guard isCurrent(key: key, generation: requestGeneration) else { return }

                let newPlayer = try playerFactory.makePlayer(data: payload.data)
                guard isCurrent(key: key, generation: requestGeneration) else {
                    newPlayer.stop()
                    return
                }
                newPlayer.onCompletion = { [weak self] successfully in
                    self?.receivePlaybackCompletion(
                        successfully: successfully,
                        key: key,
                        generation: requestGeneration
                    )
                }
                player = newPlayer
                playWhenReady(newPlayer, key: key, generation: requestGeneration)
            } catch is CancellationError {
                receiveCancellation(key: key, generation: requestGeneration)
            } catch let error as URLError where error.code == .cancelled {
                receiveCancellation(key: key, generation: requestGeneration)
            } catch {
                receiveFailure(error, key: key, generation: requestGeneration)
            }
        }
    }

    private func receiveLoadProgress(
        _ progress: BoundedURLSessionProgress,
        key: String,
        generation: UInt64
    ) {
        guard isCurrent(key: key, generation: generation), state.phase == .loading else { return }
        state = .loading(key: key, progress: progress.fractionCompleted)
    }

    private func receiveCancellation(key: String, generation: UInt64) {
        guard isCurrent(key: key, generation: generation) else { return }
        tearDownCurrentPlayback()
        state = .idle
    }

    private func receiveFailure(_ error: Error, key: String, generation: UInt64) {
        guard isCurrent(key: key, generation: generation) else { return }
        tearDownCurrentPlayback()
        state = .failed(
            key: key,
            message: (error as? LocalizedError)?.errorDescription ?? "语音加载失败"
        )
    }

    private func receivePlaybackCompletion(
        successfully: Bool,
        key: String,
        generation: UInt64
    ) {
        guard isCurrent(key: key, generation: generation), let player else { return }
        guard successfully else {
            receiveFailure(
                VoicePlaybackEngineError.unableToStartPlayback,
                key: key,
                generation: generation
            )
            return
        }
        progressTask?.cancel()
        progressTask = nil
        deactivateOwnedAudioSession()
        let duration = safeTime(player.duration)
        state = .playback(
            key: key,
            phase: .completed,
            currentTime: duration,
            duration: duration
        )
    }

    private func pauseCurrent(
        deactivateSession: Bool,
        clearsInterruptionIntent: Bool = true
    ) {
        guard let key = state.key, let player else { return }
        if clearsInterruptionIntent {
            wasPlayingBeforeInterruption = false
        }
        player.pause()
        progressTask?.cancel()
        progressTask = nil
        if deactivateSession {
            deactivateOwnedAudioSession()
        }
        state = .playback(
            key: key,
            phase: .paused,
            currentTime: safeTime(player.currentTime),
            duration: safeTime(player.duration)
        )
    }

    private func resumeCurrent(preservingPauseOnActivationFailure: Bool = false) {
        guard let key = state.key, let player, !activationPending else { return }
        playWhenReady(player, key: key, generation: generation, preservePause: preservingPauseOnActivationFailure)
    }

    private func playWhenReady(
        _ player: any VoiceAudioPlayer,
        key: String,
        generation: UInt64,
        preservePause: Bool = false
    ) {
        cancelAudioSessionReleaseRetry()
        audioSessionLeaseGeneration &+= 1
        let request = audioSessionLeaseGeneration
        activationPending = true
        notificationCenter.post(name: .tiebaVoicePlaybackWillStart, object: self)
        guard request == audioSessionLeaseGeneration, isCurrent(key: key, generation: generation) else { return }
        ownsAudioSession = true
        audioSession.activate { [weak self, audioSession] result in
            guard let self else {
                audioSession.deactivate { _ in }
                return
            }
            guard request == self.audioSessionLeaseGeneration,
                  self.isCurrent(key: key, generation: generation) else { return }
            if case let .failure(error) = result {
                self.activationPending = false
                if preservePause {
                    self.deactivateOwnedAudioSession()
                } else {
                    self.receiveFailure(error, key: key, generation: generation)
                }
                return
            }
            player.play { [weak self] started in
                guard let self, request == self.audioSessionLeaseGeneration,
                      self.isCurrent(key: key, generation: generation) else { return }
                self.activationPending = false
                if case let .failure(error) = started {
                    self.receiveFailure(error, key: key, generation: generation)
                    return
                }
                self.isAudioSessionInterrupted = false
                self.wasPlayingBeforeInterruption = false
                self.state = .playback(
                    key: key,
                    phase: .playing,
                    currentTime: self.safeTime(player.currentTime),
                    duration: self.safeTime(player.duration)
                )
                self.startProgressUpdates(key: key, generation: generation)
            }
        }
    }

    private func replayCurrent() {
        guard let player else {
            if let key = state.key { beginLoading(key: key) }
            return
        }
        player.currentTime = 0
        resumeCurrent()
    }

    private func startProgressUpdates(key: String, generation: UInt64) {
        progressTask?.cancel()
        progressTask = Task { @MainActor [weak self] in
            while Task.isCancelled == false {
                do {
                    try await Task.sleep(nanoseconds: 100_000_000)
                } catch {
                    return
                }
                guard let self,
                      isCurrent(key: key, generation: generation),
                      state.phase == .playing,
                      let player else {
                    return
                }
                await player.updateTime()
                guard !Task.isCancelled, isCurrent(key: key, generation: generation),
                      state.phase == .playing else { return }
                state = .playback(
                    key: key,
                    phase: .playing,
                    currentTime: safeTime(player.currentTime),
                    duration: safeTime(player.duration)
                )
            }
        }
    }

    private func isCurrent(key: String, generation: UInt64) -> Bool {
        self.generation == generation && state.key == key
    }

    private func tearDownCurrentPlayback() {
        stopPlayer()
        deactivateOwnedAudioSession()
    }

    private func stopPlayer() {
        loadTask?.cancel()
        loadTask = nil
        progressTask?.cancel()
        progressTask = nil
        player?.onCompletion = nil
        player?.stop()
        player = nil
        wasPlayingBeforeInterruption = false
    }

    private func deactivateOwnedAudioSession(
        transferring: Bool = false,
        completion: @escaping (Bool) -> Void = { _ in }
    ) {
        cancelAudioSessionReleaseRetry()
        if activationPending { player?.pause() }
        activationPending = false
        audioSessionLeaseGeneration &+= 1
        let request = audioSessionLeaseGeneration
        guard ownsAudioSession else {
            if transferring { audioSession.relinquish() }
            return completion(true)
        }
        audioSession.deactivate { [weak self] released in
            guard let self, request == self.audioSessionLeaseGeneration else { return completion(false) }
            if released {
                self.ownsAudioSession = false
                if transferring { self.audioSession.relinquish() }
            } else {
                self.scheduleAudioSessionReleaseRetry(request: request)
            }
            completion(released)
        }
    }

    private func scheduleAudioSessionReleaseRetry(request: UInt64) {
        audioSessionReleaseRetryTask = Task { @MainActor [weak self] in
            for delay in [100_000_000, 300_000_000, 900_000_000] as [UInt64] {
                do {
                    try await Task.sleep(nanoseconds: delay)
                } catch {
                    return
                }
                guard let self, self.audioSessionLeaseGeneration == request else { return }
                let released = await withCheckedContinuation { response in
                    self.audioSession.deactivate { response.resume(returning: $0) }
                }
                guard self.audioSessionLeaseGeneration == request else { return }
                if released {
                    self.ownsAudioSession = false
                    break
                }
            }
            if self?.audioSessionLeaseGeneration == request {
                self?.audioSessionReleaseRetryTask = nil
            }
        }
    }

    private func cancelAudioSessionReleaseRetry() {
        audioSessionReleaseRetryTask?.cancel()
        audioSessionReleaseRetryTask = nil
    }

    private func safeTime(_ value: TimeInterval) -> TimeInterval {
        value.isFinite && value > 0 ? value : 0
    }

    private func observeSystemEvents() {
        observations = [
            MainQueueObservation(
                AVAudioSession.interruptionNotification,
                center: notificationCenter,
                extract: { AudioSessionEvent.interruption(from: $0) }
            ) { [weak self] event in
                switch event {
                case .began(let reason):
                    self?.handleInterruptionBegan(reason: reason)
                case .ended(let shouldResume):
                    self?.handleInterruptionEnded(shouldResume: shouldResume)
                }
            },
            MainQueueObservation(
                AVAudioSession.routeChangeNotification,
                center: notificationCenter,
                extract: { AudioSessionEvent.routeChange(from: $0) }
            ) { [weak self] reason in
                self?.handleRouteChange(reason: reason)
            },
            MainQueueObservation(
                UIApplication.didEnterBackgroundNotification, center: notificationCenter
            ) { [weak self] in
                self?.handleApplicationDidEnterBackground()
            },
            MainQueueObservation(
                UIApplication.willEnterForegroundNotification, center: notificationCenter
            ) { [weak self] in
                self?.handleApplicationWillEnterForeground()
            }
        ]
    }
}
