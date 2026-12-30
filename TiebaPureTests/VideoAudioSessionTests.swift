import AVFoundation
import XCTest
@testable import TiebaPure

@AudioSessionActor
final class VideoAudioSessionTests: XCTestCase {
    private let hostConfiguration = MediaAudioSessionConfiguration(
        category: .ambient,
        mode: .default,
        options: [.mixWithOthers]
    )

    func testMoviePlaybackIgnoresSilentSwitchAndRestoresHostConfiguration() async throws {
        let backend = FakeMediaAudioSessionBackend(configuration: hostConfiguration)
        let coordinator = MediaAudioSessionCoordinator(backend: backend)
        let lifecycle = MediaAudioSessionHandle(owner: .video, coordinator: coordinator)

        try lifecycle.activate()

        XCTAssertTrue(lifecycle.hasActiveLease)
        XCTAssertEqual(backend.configuration, .moviePlayback)
        XCTAssertEqual(backend.activeCalls.map(\.active), [true])

        lifecycle.release()

        XCTAssertFalse(lifecycle.hasActiveLease)
        XCTAssertEqual(backend.configuration, hostConfiguration)
        XCTAssertEqual(backend.activeCalls.map(\.active), [true, false])
        XCTAssertTrue(backend.activeCalls[1].options.contains(.notifyOthersOnDeactivation))
    }

    func testActivationFailureRollsBackHostConfigurationBeforeRetry() async throws {
        let backend = FakeMediaAudioSessionBackend(
            configuration: hostConfiguration,
            activationFailuresRemaining: 1
        )
        let coordinator = MediaAudioSessionCoordinator(backend: backend)
        let lifecycle = MediaAudioSessionHandle(owner: .video, coordinator: coordinator)

        XCTAssertThrowsError(try lifecycle.activate())
        XCTAssertFalse(lifecycle.hasActiveLease)
        XCTAssertEqual(backend.configuration, hostConfiguration)
        XCTAssertEqual(backend.activeCalls.map(\.active), [true, false])

        try lifecycle.activate()
        XCTAssertTrue(lifecycle.hasActiveLease)
        XCTAssertEqual(backend.configuration, .moviePlayback)
    }

    func testLifecycleActivationAndExitReleaseAreIdempotent() async throws {
        let backend = FakeMediaAudioSessionBackend(configuration: hostConfiguration)
        let coordinator = MediaAudioSessionCoordinator(backend: backend)
        let lifecycle = MediaAudioSessionHandle(owner: .video, coordinator: coordinator)

        try lifecycle.activate()
        try lifecycle.activate()
        XCTAssertEqual(backend.activeCalls.map(\.active), [true])

        lifecycle.release()
        lifecycle.release()
        XCTAssertEqual(backend.activeCalls.map(\.active), [true, false])
        XCTAssertEqual(backend.configuration, hostConfiguration)
    }

    func testBackgroundStyleReleaseRetriesTransientDeactivationFailure() async throws {
        let backend = FakeMediaAudioSessionBackend(configuration: hostConfiguration)
        let coordinator = MediaAudioSessionCoordinator(
            backend: backend,
            releaseRetryDelays: [1_000_000]
        )
        let lifecycle = MediaAudioSessionHandle(owner: .video, coordinator: coordinator)
        try lifecycle.activate()
        backend.failNextDeactivations(1)

        lifecycle.release()

        XCTAssertFalse(lifecycle.hasActiveLease)
        try await waitUntil {
            backend.configuration == self.hostConfiguration
                && backend.activeCalls.filter { $0.active == false }.count == 2
        }
        XCTAssertEqual(backend.configurationCalls.filter { $0 == hostConfiguration }.count, 1)
    }

    func testStaleVideoLeaseCannotDeactivateNewVoiceOwner() async throws {
        let backend = FakeMediaAudioSessionBackend(configuration: hostConfiguration)
        let coordinator = MediaAudioSessionCoordinator(backend: backend)
        let videoLease = try coordinator.acquire(
            owner: .video,
            configuration: .moviePlayback
        )
        let voiceLease = try coordinator.acquire(
            owner: .voice,
            configuration: .voicePlayback
        )
        let callsBeforeStaleRelease = backend.activeCalls.count

        XCTAssertTrue(coordinator.release(videoLease))

        XCTAssertEqual(backend.activeCalls.count, callsBeforeStaleRelease)
        XCTAssertTrue(coordinator.isCurrent(voiceLease))
        XCTAssertEqual(backend.configuration, .voicePlayback)

        XCTAssertTrue(coordinator.release(voiceLease))
        XCTAssertEqual(backend.configuration, hostConfiguration)
        XCTAssertEqual(backend.configurationCalls.filter { $0 == hostConfiguration }.count, 1)
    }

    func testSameOwnerReacquisitionIssuesNewTokenAndMakesOldVideoLeaseStale() async throws {
        let backend = FakeMediaAudioSessionBackend(configuration: hostConfiguration)
        let coordinator = MediaAudioSessionCoordinator(backend: backend)
        let firstLease = try coordinator.acquire(
            owner: .video,
            configuration: .moviePlayback
        )
        let secondLease = try coordinator.acquire(
            owner: .video,
            configuration: .moviePlayback
        )
        let callsBeforeStaleRelease = backend.activeCalls.count

        XCTAssertNotEqual(firstLease, secondLease)
        XCTAssertTrue(coordinator.release(firstLease))
        XCTAssertEqual(backend.activeCalls.count, callsBeforeStaleRelease)
        XCTAssertTrue(coordinator.isCurrent(secondLease))
        XCTAssertEqual(backend.configuration, .moviePlayback)

        XCTAssertTrue(coordinator.release(secondLease))
        XCTAssertEqual(backend.configuration, hostConfiguration)
    }

    func testFailedOwnerHandoffKeepsPreviousLeaseCurrentUntilReleaseSucceeds() async throws {
        let backend = FakeMediaAudioSessionBackend(configuration: hostConfiguration)
        let coordinator = MediaAudioSessionCoordinator(
            backend: backend,
            releaseRetryDelays: []
        )
        let videoLease = try coordinator.acquire(
            owner: .video,
            configuration: .moviePlayback
        )
        backend.failNextDeactivations(1)

        XCTAssertThrowsError(try coordinator.acquire(
            owner: .voice,
            configuration: .voicePlayback
        ))

        XCTAssertTrue(coordinator.isCurrent(videoLease))
        XCTAssertEqual(backend.configuration, .moviePlayback)
        XCTAssertTrue(coordinator.release(videoLease))
        XCTAssertEqual(backend.configuration, hostConfiguration)
    }

    func testRecoveredOwnerHandoffFailureDoesNotLaterReleasePreviousLease() async throws {
        let backend = FakeMediaAudioSessionBackend(configuration: hostConfiguration)
        let coordinator = MediaAudioSessionCoordinator(
            backend: backend,
            releaseRetryDelays: [5_000_000]
        )
        let videoLease = try coordinator.acquire(
            owner: .video,
            configuration: .moviePlayback
        )
        backend.failNextDeactivations(1)

        XCTAssertThrowsError(try coordinator.acquire(
            owner: .voice,
            configuration: .voicePlayback
        ))
        try await Task.sleep(nanoseconds: 25_000_000)

        XCTAssertTrue(coordinator.isCurrent(videoLease))
        XCTAssertEqual(backend.configuration, .moviePlayback)
        XCTAssertEqual(backend.activeCalls.filter { $0.active == false }.count, 1)

        XCTAssertTrue(coordinator.release(videoLease))
        XCTAssertEqual(backend.configuration, hostConfiguration)
    }

    func testVideoAndVoiceControllersShareTokenizedProcessCoordinator() async throws {
        let backend = FakeMediaAudioSessionBackend(configuration: hostConfiguration)
        let coordinator = MediaAudioSessionCoordinator(backend: backend)
        let video = MediaAudioSessionHandle(owner: .video, coordinator: coordinator)
        let voice = MediaAudioSessionHandle(owner: .voice, coordinator: coordinator)

        try video.activate()
        try voice.activate()
        XCTAssertEqual(backend.configuration, .voicePlayback)

        video.release()
        XCTAssertEqual(backend.configuration, .voicePlayback)

        XCTAssertTrue(voice.release())
        XCTAssertEqual(backend.configuration, hostConfiguration)

        try voice.activate()
        try video.activate()
        XCTAssertEqual(backend.configuration, .moviePlayback)

        XCTAssertTrue(voice.release())
        XCTAssertEqual(backend.configuration, .moviePlayback)
        video.release()
        XCTAssertEqual(backend.configuration, hostConfiguration)
    }

    func testWaitingAndPlayingRequireSessionButPausedDoesNotReleaseByStatusAlone() async {
        XCTAssertTrue(VideoAudioSessionPlaybackPolicy.requiresActiveSession(for: .playing))
        XCTAssertTrue(VideoAudioSessionPlaybackPolicy.requiresActiveSession(
            for: .waitingToPlayAtSpecifiedRate
        ))
        XCTAssertFalse(VideoAudioSessionPlaybackPolicy.requiresActiveSession(for: .paused))
    }

    func testOnlyHeadphoneStyleRouteLossRequiresProtectivePause() async {
        XCTAssertTrue(VideoAudioSessionPlaybackPolicy.shouldPauseForRouteChange(
            .oldDeviceUnavailable
        ))
        XCTAssertFalse(VideoAudioSessionPlaybackPolicy.shouldPauseForRouteChange(.newDeviceAvailable))
        XCTAssertFalse(VideoAudioSessionPlaybackPolicy.shouldPauseForRouteChange(.categoryChange))
    }

    private func waitUntil(
        timeoutNanoseconds: UInt64 = 500_000_000,
        condition: @escaping @AudioSessionActor () -> Bool
    ) async throws {
        let deadline = DispatchTime.now().uptimeNanoseconds + timeoutNanoseconds
        while condition() == false {
            guard DispatchTime.now().uptimeNanoseconds < deadline else {
                return XCTFail("Timed out waiting for audio session state")
            }
            try await Task.sleep(nanoseconds: 1_000_000)
        }
    }
}

@MainActor
final class MediaAudioSessionCommandTests: XCTestCase {
    private func finishCommands() async {
        await withCheckedContinuation { continuation in
            AudioSessionCommands.submit({}) { _ in continuation.resume() }
        }
    }

    func testClosingBeforeVoiceHandoffCompletesCannotStartTheMovie() async {
        let backend = await FakeMediaAudioSessionBackend(configuration: .voicePlayback)
        let coordinator = await MediaAudioSessionCoordinator(backend: backend)
        let session = MediaAudioSessionHandle(owner: .video, coordinator: coordinator)
        let video = VideoAudioSessionLifecycle(session: session)
        var release: ((Bool) -> Void)?
        video.activate(afterReleasingVoice: { release = $0 }) { _ in
            XCTFail("A dismissed movie cannot consume a late handoff")
        }
        video.deactivate()
        XCTAssertNotNil(release)
        release?(true)
        await finishCommands()
        let calls = await backend.activeCalls
        XCTAssertTrue(calls.isEmpty)
        XCTAssertFalse(video.hasActiveLease)
    }

    func testRapidCloseAndReopenPreservesOrderAndRunsOffMainThread() async {
        let backend = await FakeMediaAudioSessionBackend(configuration: .voicePlayback)
        let coordinator = await MediaAudioSessionCoordinator(backend: backend)
        let session = MediaAudioSessionHandle(owner: .video, coordinator: coordinator)
        let video = VideoAudioSessionLifecycle(session: session)
        video.activate(afterReleasingVoice: { $0(true) }) { _ in
            XCTFail("The old request cannot start playback")
        }
        video.deactivate()
        var starts = 0
        video.activate(afterReleasingVoice: { $0(true) }) { result in
            if case .success = result { starts += 1 }
        }
        await finishCommands()
        XCTAssertTrue(video.hasActiveLease)
        XCTAssertEqual(starts, 1)
        video.deactivate()
        await finishCommands()
        let calls = await backend.activeCalls
        XCTAssertEqual(calls.map(\.active), [true, false, true, false])
        XCTAssertFalse(calls.contains(where: \.onMainThread))
        let restored = await backend.configuration
        XCTAssertEqual(restored, .voicePlayback)
    }

    func testFailedHandoffAndActivationAllowRetry() async {
        let backend = await FakeMediaAudioSessionBackend(configuration: .voicePlayback, activationFailuresRemaining: 1)
        let coordinator = await MediaAudioSessionCoordinator(backend: backend)
        let handle = MediaAudioSessionHandle(owner: .video, coordinator: coordinator)
        let video = VideoAudioSessionLifecycle(session: handle)
        var results: [Bool] = []
        for ready in [false, true, true] {
            video.activate(afterReleasingVoice: { $0(ready) }) { result in
                switch result {
                case .success: results.append(true)
                case .failure: results.append(false)
                }
            }
            await finishCommands()
        }
        XCTAssertEqual(results, [false, false, true])
        XCTAssertTrue(video.hasActiveLease)
        video.deactivate()
        await finishCommands()
        let calls = await backend.activeCalls
        XCTAssertEqual(calls.map(\.active), [true, false, true, false])
    }
}

@AudioSessionActor
private final class FakeMediaAudioSessionBackend: MediaAudioSessionBackend {
    struct ActiveCall {
        let active: Bool
        let options: AVAudioSession.SetActiveOptions
        let onMainThread = Thread.isMainThread
    }

    var configuration: MediaAudioSessionConfiguration
    private(set) var configurationCalls: [MediaAudioSessionConfiguration] = []
    private(set) var activeCalls: [ActiveCall] = []
    private var activationFailuresRemaining: Int
    private var deactivationFailuresRemaining = 0

    init(
        configuration: MediaAudioSessionConfiguration,
        activationFailuresRemaining: Int = 0
    ) {
        self.configuration = configuration
        self.activationFailuresRemaining = activationFailuresRemaining
    }

    func failNextDeactivations(_ count: Int) {
        deactivationFailuresRemaining = count
    }

    func setConfiguration(_ configuration: MediaAudioSessionConfiguration) throws {
        configurationCalls.append(configuration)
        self.configuration = configuration
    }

    func setActive(_ active: Bool, options: AVAudioSession.SetActiveOptions) throws {
        activeCalls.append(ActiveCall(active: active, options: options))
        if active, activationFailuresRemaining > 0 {
            activationFailuresRemaining -= 1
            throw FakeMediaAudioSessionError.activationFailed
        }
        if active == false, deactivationFailuresRemaining > 0 {
            deactivationFailuresRemaining -= 1
            throw FakeMediaAudioSessionError.deactivationFailed
        }
    }
}

private enum FakeMediaAudioSessionError: Error {
    case activationFailed
    case deactivationFailed
}
