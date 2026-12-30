import SwiftProtobuf
import XCTest
import os
@testable import TiebaPure

final class SecurityRegressionTests: XCTestCase {
    override func tearDown() {
        SecurityURLProtocol.reset()
        super.tearDown()
    }

    func testKeychainUpdatesExistingItemWithoutDeleteFirst() async throws {
        let securityOperations = InMemoryKeychainSecurityOperations()
        let service = KeychainAccountStoreService(
            service: "dev.infinityf4p.tiebapure.tests.\(UUID().uuidString)",
            account: "update",
            securityOperations: securityOperations
        )
        try await service.saveData(Data("first".utf8))
        try await service.saveData(Data("second".utf8))
        let loaded = try await service.loadData()

        XCTAssertEqual(loaded, Data("second".utf8))
        XCTAssertEqual(securityOperations.calls, [.update, .add, .update, .copy])
        XCTAssertFalse(securityOperations.calls.contains(.delete))

        try await service.clearData()
        XCTAssertEqual(securityOperations.calls.last, .delete)
    }

    func testAccountEncodingDoesNotPersistCompleteCookieField() throws {
        let account = FixtureTiebaAPI.account
        let json = try XCTUnwrap(String(data: JSONEncoder().encode(account), encoding: .utf8))
        XCTAssertFalse(json.contains("\"cookie\""))
        XCTAssertFalse(json.contains("Cookie:"))
    }

    @MainActor
    func testCancellationDuringAccountSaveRollsBackWithoutPublishingLogin() async throws {
        let service = ControlledSaveAccountStoreService()
        let store = AccountStore(service: service)
        var publishedAccounts: [Account] = []
        let observation = store.accountDidChange.compactMap { $0 }.sink {
            publishedAccounts.append($0)
        }

        let saveTask = Task {
            try await store.save(FixtureTiebaAPI.account)
        }
        for _ in 0..<200 {
            if await service.hasPendingSave() { break }
            await Task.yield()
        }
        let didStartSaving = await service.hasPendingSave()
        XCTAssertTrue(didStartSaving)

        saveTask.cancel()
        await service.finishPendingSave()
        do {
            try await saveTask.value
            XCTFail("Expected cancellation")
        } catch is CancellationError {
        }

        let persisted = try await store.load()
        XCTAssertNil(persisted)
        XCTAssertTrue(publishedAccounts.isEmpty)
        withExtendedLifetime(observation) {}
    }

    @MainActor
    func testPublishedLoginRemainsSavedWhenSheetDismissalCancelsValidationTask() async throws {
        let store = AccountStore(service: MemoryAccountStoreService())
        var saveTask: Task<Void, Error>?
        let observation = store.accountDidChange.sink { account in
            if account != nil {
                saveTask?.cancel()
            }
        }

        saveTask = Task {
            try await store.save(FixtureTiebaAPI.account)
        }
        try await saveTask?.value

        let persistedAccount = try await store.load()
        XCTAssertEqual(persistedAccount, FixtureTiebaAPI.account)
        withExtendedLifetime(observation) {}
    }

    @MainActor
    func testCancelledSaveNeverRestoresUnsafePreviousCredentials() async throws {
        var unsafeAccount = FixtureTiebaAPI.account
        unsafeAccount.stoken = "unsafe; INJECTED=true"
        let service = ControlledSaveAccountStoreService(
            data: try JSONEncoder().encode(unsafeAccount)
        )
        let store = AccountStore(service: service)

        let saveTask = Task {
            try await store.save(FixtureTiebaAPI.account)
        }
        for _ in 0..<200 {
            if await service.hasPendingSave() { break }
            await Task.yield()
        }
        let didStartSaving = await service.hasPendingSave()
        XCTAssertTrue(didStartSaving)

        saveTask.cancel()
        await service.finishPendingSave()
        do {
            try await saveTask.value
            XCTFail("Expected cancellation")
        } catch is CancellationError {
        }

        let remainingData = try await service.loadData()
        XCTAssertNil(remainingData)
    }

    func testBoundedResponseRejectsDeclaredOverflow() async throws {
        SecurityURLProtocol.response.payload = Data(repeating: 0x41, count: 9)
        SecurityURLProtocol.response.declaredContentLength = 9
        let loader = BoundedURLSession(session: Self.session())
        do {
            _ = try await loader.data(for: URLRequest(url: URL(string: "https://example.com/large")!), maximumBytes: 8)
            XCTFail("Expected response cap")
        } catch {
            XCTAssertEqual(error as? TiebaHTTPError, .responseTooLarge(limit: 8))
        }
    }

    func testBoundedResponseRejectsAccumulatedOverflowWithoutDeclaredLength() async throws {
        SecurityURLProtocol.response.payload = Data(repeating: 0x41, count: 64 * 1_024)
        SecurityURLProtocol.response.declaredContentLength = nil
        let loader = BoundedURLSession(session: Self.session())
        do {
            _ = try await loader.data(
                for: URLRequest(url: URL(string: "https://example.com/chunked")!),
                maximumBytes: 8
            )
            XCTFail("Expected streamed response cap")
        } catch {
            XCTAssertEqual(error as? TiebaHTTPError, .responseTooLarge(limit: 8))
        }
    }

    func testStubDeliversUndelayedChunksInWireOrderBeforeFinishing() async throws {
        let bytes = Data(UInt8.min...UInt8.max)
        SecurityURLProtocol.response.chunks = bytes.map { Data([$0]) }
        let session = Self.session()
        defer { session.invalidateAndCancel() }
        let url = try XCTUnwrap(URL(string: "https://fixture.invalid/ordered"))
        let (received, _) = try await session.data(from: url)
        XCTAssertEqual(received, bytes)
    }

    func testBoundedResponseReportsMonotonicProgressForChunkedResponse() async throws {
        let chunkSize = 64 * 1_024
        SecurityURLProtocol.response.chunks = [
            Data(repeating: 0x41, count: chunkSize),
            Data(repeating: 0x42, count: chunkSize),
            Data(repeating: 0x43, count: chunkSize)
        ]
        SecurityURLProtocol.response.declaredContentLength = chunkSize * 3
        SecurityURLProtocol.response.chunkDelay = 0.02
        let recorder = ProgressRecorder()
        let loader = BoundedURLSession(session: Self.session())

        let (data, _) = try await loader.data(
            for: URLRequest(url: URL(string: "https://example.com/progress")!),
            maximumBytes: chunkSize * 4,
            onProgress: { progress in
                await recorder.record(progress)
            }
        )

        let progress = await recorder.values()
        XCTAssertEqual(data.count, chunkSize * 3)
        XCTAssertEqual(progress.first, .init(receivedBytes: 0, expectedBytes: chunkSize * 3))
        XCTAssertEqual(progress.last, .init(receivedBytes: chunkSize * 3, expectedBytes: chunkSize * 3))
        XCTAssertTrue(zip(progress, progress.dropFirst()).allSatisfy {
            $0.receivedBytes <= $1.receivedBytes
        })
        XCTAssertTrue(progress.allSatisfy { $0.expectedBytes == chunkSize * 3 })
    }

    func testBoundedResponseDoesNotReportProgressPastStreamedLimit() async throws {
        let chunkSize = 64 * 1_024
        SecurityURLProtocol.response.chunks = [
            Data(repeating: 0x41, count: chunkSize),
            Data(repeating: 0x42, count: chunkSize)
        ]
        SecurityURLProtocol.response.declaredContentLength = nil
        SecurityURLProtocol.response.chunkDelay = 0.02
        let recorder = ProgressRecorder()
        let loader = BoundedURLSession(session: Self.session())
        let limit = 100_000

        do {
            _ = try await loader.data(
                for: URLRequest(url: URL(string: "https://example.com/progress-overflow")!),
                maximumBytes: limit,
                onProgress: { progress in
                    await recorder.record(progress)
                }
            )
            XCTFail("Expected streamed response cap")
        } catch {
            XCTAssertEqual(error as? TiebaHTTPError, .responseTooLarge(limit: limit))
        }

        let progress = await recorder.values()
        XCTAssertEqual(progress.first?.receivedBytes, 0)
        XCTAssertTrue(progress.allSatisfy { $0.receivedBytes <= limit })
        XCTAssertEqual(progress.last?.receivedBytes, chunkSize)
    }

    func testBoundedResponseCancellationStopsFurtherProgressUpdates() async throws {
        let chunkSize = 64 * 1_024
        SecurityURLProtocol.response.chunks = [
            Data(repeating: 0x41, count: chunkSize),
            Data(repeating: 0x42, count: chunkSize),
            Data(repeating: 0x43, count: chunkSize)
        ]
        SecurityURLProtocol.response.declaredContentLength = chunkSize * 3
        SecurityURLProtocol.response.chunkDelay = 0.25
        let recorder = ProgressRecorder()
        let loader = BoundedURLSession(session: Self.session())
        let task = Task {
            try await loader.data(
                for: URLRequest(url: URL(string: "https://example.com/progress-cancel")!),
                maximumBytes: chunkSize * 4,
                onProgress: { progress in
                    await recorder.record(progress)
                }
            )
        }

        await recorder.waitForPositiveProgress()
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("Expected cancellation")
        } catch is CancellationError {
        } catch let error as URLError {
            XCTAssertEqual(error.code, .cancelled)
        }

        let progressAtCancellation = await recorder.values()
        try await Task.sleep(nanoseconds: 600_000_000)
        let progressAfterCancellation = await recorder.values()
        XCTAssertEqual(progressAfterCancellation, progressAtCancellation)
    }

    func testImageMIMEValidationRejectsNonImageResponse() async throws {
        SecurityURLProtocol.response.payload = Data("not an image".utf8)
        SecurityURLProtocol.response.mimeType = "text/html"
        let loader = BoundedURLSession(session: Self.session())
        do {
            _ = try await loader.data(
                for: URLRequest(url: URL(string: "https://example.com/image")!),
                maximumBytes: 100,
                requiredMIMEPrefix: "image/"
            )
            XCTFail("Expected MIME rejection")
        } catch {
            XCTAssertEqual(error as? TiebaHTTPError, .invalidMIMEType("text/html"))
        }
    }

    func testImageMetadataUsesBodyFreeHeadWithoutRangeFallback() async throws {
        SecurityURLProtocol.response.payload = Data()
        SecurityURLProtocol.response.mimeType = "image/jpeg"
        SecurityURLProtocol.response.declaredContentLength = 3_670_016
        let client = TiebaImageMetadataClient(
            session: Self.session(),
            redirectScope: .publicHTTPS
        )
        let url = try XCTUnwrap(URL(string: "https://example.com/original.jpg"))

        let contentLength = try await client.contentLength(from: url)

        XCTAssertEqual(contentLength, 3_670_016)
        XCTAssertEqual(SecurityURLProtocol.startCount, 1)
        XCTAssertEqual(SecurityURLProtocol.lastRequestMethod, "HEAD")
        XCTAssertNil(SecurityURLProtocol.lastRangeHeader)
    }

    func testImageDecodePolicyRejectsPixelBombDimensions() {
        XCTAssertTrue(TiebaImageDecodePolicy.allows(width: 4_096, height: 4_096))
        XCTAssertEqual(TiebaImageDecodePolicy.maximumPreviewDecodedPixelSize, 2_560)
        XCTAssertEqual(TiebaImageDecodePolicy.maximumPreviewDisplayScale, 3)
        XCTAssertEqual(
            TiebaImageDecodePolicy.previewTargetPixelSize(
                for: CGSize(width: 36, height: 36),
                displayScale: 3
            ),
            128
        )
        XCTAssertEqual(
            TiebaImageDecodePolicy.previewTargetPixelSize(
                for: CGSize(width: 180, height: 120),
                displayScale: 3
            ),
            640
        )
        XCTAssertEqual(
            TiebaImageDecodePolicy.previewTargetPixelSize(
                for: CGSize(width: 1_024, height: 768),
                displayScale: 3
            ),
            2_560
        )
        XCTAssertFalse(TiebaImageDecodePolicy.allows(width: 100_000, height: 1))
        XCTAssertFalse(TiebaImageDecodePolicy.allows(width: 20_000, height: 20_000))
        XCTAssertFalse(TiebaImageDecodePolicy.allows(width: Int.max, height: 2))
    }

    @MainActor
    func testImagePipelineDownsamplesEachRequestedPreviewTier() async throws {
        SecurityURLProtocol.response.payload = try XCTUnwrap(Self.largePNGData())
        SecurityURLProtocol.response.mimeType = "image/png"
        let pipeline = Self.imagePipeline()
        let url = try XCTUnwrap(URL(string: "https://example.com/large-preview.png"))

        let small = try await pipeline.image(from: [url], targetPixelSize: 128)
        let medium = try await pipeline.image(from: [url], targetPixelSize: 512)

        XCTAssertLessThanOrEqual(max(
            try XCTUnwrap(small.cgImage).width,
            try XCTUnwrap(small.cgImage).height
        ), 128)
        XCTAssertLessThanOrEqual(max(
            try XCTUnwrap(medium.cgImage).width,
            try XCTUnwrap(medium.cgImage).height
        ), 512)
        XCTAssertGreaterThan(
            max(try XCTUnwrap(medium.cgImage).width, try XCTUnwrap(medium.cgImage).height),
            max(try XCTUnwrap(small.cgImage).width, try XCTUnwrap(small.cgImage).height)
        )
        XCTAssertEqual(SecurityURLProtocol.startCount, 2)
    }

    func testImagePipelineCancelsDownloadAfterLastWaiterLeaves() async throws {
        SecurityURLProtocol.response.payload = Self.onePixelPNGData
        SecurityURLProtocol.response.mimeType = "image/png"
        SecurityURLProtocol.response.delay = 5
        let pipeline = Self.imagePipeline()
        let url = try XCTUnwrap(URL(string: "https://example.com/cancelled-preview.png"))
        let task = Task {
            try await pipeline.image(from: [url], targetPixelSize: 128)
        }

        try await Self.waitForImageRequestStart()
        task.cancel()
        try await Self.waitForImageRequestStop()

        do {
            _ = try await task.value
            XCTFail("Expected cancellation")
        } catch is CancellationError {
        } catch let error as URLError {
            XCTAssertEqual(error.code, .cancelled)
        }
        XCTAssertEqual(SecurityURLProtocol.startCount, 1)
        XCTAssertEqual(SecurityURLProtocol.stopCount, 1)
    }

    @MainActor
    func testImagePipelineKeepsSharedDownloadUntilEveryWaiterLeaves() async throws {
        SecurityURLProtocol.response.payload = Self.onePixelPNGData
        SecurityURLProtocol.response.mimeType = "image/png"
        SecurityURLProtocol.response.delay = 1
        let pipeline = Self.imagePipeline()
        let url = try XCTUnwrap(URL(string: "https://example.com/shared-preview.png"))
        let first = Task {
            try await pipeline.image(from: [url], targetPixelSize: 128)
        }
        let second = Task {
            try await pipeline.image(from: [url], targetPixelSize: 128)
        }

        try await Self.waitForImageWaiterCount(2, pipeline: pipeline)
        first.cancel()
        let cancelled = expectation(description: "Cancelled waiter returns before shared response")
        Task {
            do {
                _ = try await first.value
                XCTFail("Cancelled waiter unexpectedly succeeded")
                cancelled.fulfill()
            } catch is CancellationError {
                cancelled.fulfill()
            } catch let error as URLError where error.code == .cancelled {
                cancelled.fulfill()
            } catch {
                XCTFail("Unexpected cancellation error: \(error)")
            }
        }

        await fulfillment(of: [cancelled], timeout: 0.4)
        XCTAssertEqual(SecurityURLProtocol.stopCount, 0)
        let remainingWaiters = await pipeline.inFlightWaiterCountForTesting()
        XCTAssertEqual(remainingWaiters, 1)

        let image = try await second.value
        XCTAssertNotNil(image.cgImage)
        XCTAssertEqual(SecurityURLProtocol.startCount, 1)
    }

    func testImageDownloadValidatesDataAndUsesDetectedFileType() async throws {
        SecurityURLProtocol.response.payload = try XCTUnwrap(Data(base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="
        ))
        SecurityURLProtocol.response.mimeType = "image/png"
        let client = TiebaImageDownloadClient(
            session: Self.session(),
            redirectScope: .publicHTTPS
        )
        let url = try XCTUnwrap(URL(string: "https://example.com/original.jpg"))

        let payload = try await client.download(from: url)

        XCTAssertEqual(payload.data, SecurityURLProtocol.response.payload)
        XCTAssertEqual(payload.mimeType, "image/png")
        XCTAssertEqual(payload.fileName, "original.png")
    }

    func testImageDownloadUpgradesInsecureSourceAndStillRejectsPrivateTargets() async throws {
        SecurityURLProtocol.response.payload = try XCTUnwrap(Data(base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="
        ))
        SecurityURLProtocol.response.mimeType = "image/png"
        let client = TiebaImageDownloadClient(
            session: Self.session(),
            redirectScope: .publicHTTPS
        )
        let url = try XCTUnwrap(URL(string: "http://example.com/original.jpg"))

        // A legacy http source is upgraded to https instead of being dropped;
        // nothing is ever fetched over plain http.
        let payload = try await client.download(from: url)
        XCTAssertEqual(payload.data, SecurityURLProtocol.response.payload)
        XCTAssertEqual(SecurityURLProtocol.lastRequestURL?.scheme, "https")

        for rejected in ["http://127.0.0.1/original.jpg", "file:///tmp/original.jpg"] {
            let rejectedURL = try XCTUnwrap(URL(string: rejected))
            do {
                _ = try await client.download(from: rejectedURL)
                XCTFail("Expected rejection for \(rejected)")
            } catch {
                XCTAssertEqual(error as? TiebaImageDownloadError, .invalidURL)
            }
        }
    }

    private func mediaSample(brand: String) -> Data {
        Data([0, 0, 0, 24]) + Data("ftyp".utf8) + Data(brand.utf8)
            + Data([0, 0, 0, 0]) + Data("isommp42".utf8)
    }

    func testVideoDownloadRejectsMislabeledImagesAndTextWithNoLeakedFiles() async throws {
        let directory = try Self.makeVideoTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let client = TiebaVideoDownloadClient(
            configuration: Self.sessionConfiguration(),
            temporaryDirectory: directory
        )
        let source = try XCTUnwrap(URL(string: "https://tb-video.bdstatic.com/mislabeled.mp4"))
        for payload in [Data("<html>try again".utf8), mediaSample(brand: "heic"), mediaSample(brand: "avif")] {
            SecurityURLProtocol.response.payload = payload
            SecurityURLProtocol.response.mimeType = "video/mp4"
            do {
                let lease = try await client.download(from: source)
                lease.release()
                XCTFail("A non-video response must not reach the player")
            } catch {
                XCTAssertEqual(error as? TiebaVideoDownloadError, .invalidResponse)
            }
            XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
        }
    }

    func testOfflineVideoHonorsTheClientLimitAndNeverDeletesTheSavedFile() async throws {
        let directory = try Self.makeVideoTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        SavedThreadMediaAuthorization.shared.register(rootURL: directory)
        let source = directory.appendingPathComponent("demo.mp4")
        let payload = mediaSample(brand: "isom")
        try payload.write(to: source)
        let client = TiebaVideoDownloadClient(maximumBytes: payload.count)
        let lease = try await client.download(from: source)
        lease.release()
        XCTAssertEqual(try Data(contentsOf: source), payload)
        try (payload + Data([0])).write(to: source)
        do {
            _ = try await client.download(from: source)
            XCTFail("The client limit applies to offline playback too")
        } catch {
            XCTAssertEqual(error as? TiebaVideoDownloadError, .responseTooLarge(limit: payload.count))
        }
        try mediaSample(brand: "avif").write(to: source)
        do {
            _ = try await client.download(from: source)
            XCTFail("An image is not a video")
        } catch {
            XCTAssertEqual(error as? TiebaVideoDownloadError, .invalidResponse)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
    }

    func testVideoDownloadStreamsTrustedMP4ToLeaseAndReleaseDeletesFile() async throws {
        let sample = mediaSample(brand: "isom") + Data(repeating: 0x5a, count: 128 * 1_024)
        SecurityURLProtocol.response.payload = sample
        SecurityURLProtocol.response.chunks = [Data(sample.prefix(7)), Data(sample.dropFirst(7))]
        SecurityURLProtocol.response.mimeType = "video/mp4"
        let directory = try Self.makeVideoTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let client = TiebaVideoDownloadClient(
            configuration: Self.sessionConfiguration(),
            maximumBytes: 256 * 1_024,
            temporaryDirectory: directory
        )
        let source = try XCTUnwrap(URL(
            string: "https://tb-video.bdstatic.com/tieba-smallvideo/demo.mp4"
        ))

        let lease = try await client.download(from: source)

        XCTAssertTrue(FileManager.default.fileExists(atPath: lease.fileURL.path))
        XCTAssertEqual(try Data(contentsOf: lease.fileURL), SecurityURLProtocol.response.payload)
        lease.release()
        XCTAssertFalse(FileManager.default.fileExists(atPath: lease.fileURL.path))
    }

    func testVideoDownloadRejectsDeclaredAndCumulativeOversizeAndCleansFiles() async throws {
        let source = try XCTUnwrap(URL(
            string: "https://tb-video.bdstatic.com/tieba-smallvideo/oversize.mp4"
        ))

        for usesDeclaredLength in [true, false] {
            SecurityURLProtocol.response.payload = Data(repeating: 0x4d, count: 9)
            SecurityURLProtocol.response.chunks = usesDeclaredLength
                ? nil
                : [Data(repeating: 0x4d, count: 4), Data(repeating: 0x4e, count: 5)]
            SecurityURLProtocol.response.chunkDelay = usesDeclaredLength ? 0 : 0.01
            SecurityURLProtocol.response.mimeType = "video/mp4"
            SecurityURLProtocol.response.declaredContentLength = usesDeclaredLength ? 9 : nil
            let directory = try Self.makeVideoTemporaryDirectory()
            defer { try? FileManager.default.removeItem(at: directory) }
            let client = TiebaVideoDownloadClient(
                configuration: Self.sessionConfiguration(),
                maximumBytes: 8,
                temporaryDirectory: directory
            )

            do {
                _ = try await client.download(from: source)
                XCTFail("Expected video size rejection")
            } catch {
                XCTAssertEqual(
                    error as? TiebaVideoDownloadError,
                    .responseTooLarge(limit: 8)
                )
            }
            XCTAssertEqual(
                try FileManager.default.contentsOfDirectory(atPath: directory.path),
                []
            )
            SecurityURLProtocol.response.chunks = nil
            SecurityURLProtocol.response.chunkDelay = 0
            SecurityURLProtocol.response.declaredContentLength = nil
        }
    }

    func testVideoDownloadRejectsNonVideoMIMEAndCleansFile() async throws {
        SecurityURLProtocol.response.payload = Data("not video".utf8)
        SecurityURLProtocol.response.mimeType = "text/html"
        let directory = try Self.makeVideoTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let client = TiebaVideoDownloadClient(
            configuration: Self.sessionConfiguration(),
            temporaryDirectory: directory
        )
        let source = try XCTUnwrap(URL(
            string: "https://tb-video.bdstatic.com/tieba-smallvideo/not-video.mp4"
        ))

        do {
            _ = try await client.download(from: source)
            XCTFail("Expected video MIME rejection")
        } catch {
            XCTAssertEqual(
                error as? TiebaVideoDownloadError,
                .invalidMIMEType("text/html")
            )
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), [])
    }

    func testCancellingVideoDownloadStopsRequestAndCleansTemporaryFile() async throws {
        SecurityURLProtocol.response.payload = Data(repeating: 0x5a, count: 1_024)
        SecurityURLProtocol.response.mimeType = "video/mp4"
        SecurityURLProtocol.response.delay = 5
        let directory = try Self.makeVideoTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let client = TiebaVideoDownloadClient(
            configuration: Self.sessionConfiguration(),
            temporaryDirectory: directory
        )
        let source = try XCTUnwrap(URL(
            string: "https://tb-video.bdstatic.com/tieba-smallvideo/cancel.mp4"
        ))
        let task = Task {
            try await client.download(from: source)
        }

        try await Self.waitForImageRequestStart()
        task.cancel()

        do {
            _ = try await task.value
            XCTFail("Expected video download cancellation")
        } catch is CancellationError {
        } catch let error as URLError {
            XCTAssertEqual(error.code, .cancelled)
        }
        try await Self.waitForImageRequestStop()
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), [])
    }

    func testRequestBuilderRejectsOverflowingRemoteIdentifiersAndPages() async throws {
        let api = TiebaAPI(client: TiebaHTTPClient(session: Self.session()), requestBuilder: .fixture)

        do {
            _ = try await api.threadPage(
                account: nil,
                threadID: 1,
                page: 1,
                postID: UInt64.max
            )
            XCTFail("Expected overflowing post identifier rejection")
        } catch {
            XCTAssertEqual(
                error as? TiebaRequestValidationError,
                .invalidIdentifier(UInt64.max)
            )
        }

        do {
            _ = try await api.personalizedThreads(account: nil, page: -1, loadType: 1)
            XCTFail("Expected invalid page rejection")
        } catch {
            XCTAssertEqual(error as? TiebaRequestValidationError, .invalidPage(-1))
        }
    }

    func testBoundedResponsePropagatesCancellation() async throws {
        SecurityURLProtocol.response.payload = Data("late".utf8)
        SecurityURLProtocol.response.delay = 2
        let loader = BoundedURLSession(session: Self.session())
        let task = Task {
            try await loader.data(
                for: URLRequest(url: URL(string: "https://example.com/slow")!),
                maximumBytes: 100
            )
        }
        try await Task.sleep(nanoseconds: 50_000_000)
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("Expected cancellation")
        } catch is CancellationError {
            return
        } catch let error as URLError {
            XCTAssertEqual(error.code, .cancelled)
        }
    }

    func testBusinessErrorsAndExpiredSessionAreDistinct() throws {
        XCTAssertNoThrow(try TiebaResponseValidator.validate(code: 0, message: ""))
        XCTAssertThrowsError(try TiebaResponseValidator.validate(code: 12, message: "业务错误")) {
            XCTAssertEqual($0 as? TiebaAPIError, .response(code: 12, message: "业务错误"))
        }
        XCTAssertThrowsError(
            try TiebaResponseValidator.validate(code: 4, message: "贴子可能已被删除")
        ) {
            XCTAssertEqual(
                $0 as? TiebaAPIError,
                .response(code: 4, message: "贴子可能已被删除")
            )
        }
        XCTAssertThrowsError(
            try TiebaResponseValidator.validate(code: 4, message: "登录已失效")
        ) {
            XCTAssertEqual(
                $0 as? TiebaAPIError,
                .sessionExpired(code: 4, message: "登录已失效")
            )
        }
        XCTAssertThrowsError(try TiebaResponseValidator.validate(code: 110001, message: "登录失效")) {
            XCTAssertEqual($0 as? TiebaAPIError, .sessionExpired(code: 110001, message: "登录失效"))
        }
    }

    func testForumFallbackOnlyAcceptsDecodeIncompatibility() {
        let decodingError = DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "fixture"))
        XCTAssertTrue(TiebaAPI.shouldFallbackFromForumProtobuf(decodingError))
        XCTAssertTrue(TiebaAPI.shouldFallbackFromForumProtobuf(BinaryDecodingError.truncated))
        XCTAssertFalse(TiebaAPI.shouldFallbackFromForumProtobuf(URLError(.notConnectedToInternet)))
        XCTAssertFalse(TiebaAPI.shouldFallbackFromForumProtobuf(CancellationError()))
        XCTAssertFalse(TiebaAPI.shouldFallbackFromForumProtobuf(TiebaAPIError.response(code: 1, message: "业务错误")))
        XCTAssertFalse(TiebaAPI.shouldFallbackFromForumProtobuf(TiebaAPIError.emptyResponse))
    }

    @MainActor
    func testLogoutFailureKeepsStoredAccount() async throws {
        let store = AccountStore(service: MemoryAccountStoreService())
        try await store.save(FixtureTiebaAPI.account)
        let coordinator = LogoutCoordinator(accountStore: store, artifactCleaner: FailingArtifactCleaner())

        do {
            try await coordinator.logOut()
            XCTFail("Expected logout failure")
        } catch {
            let persisted = try await store.load()
            XCTAssertEqual(persisted, FixtureTiebaAPI.account)
        }
    }

    @MainActor
    func testCompleteLogoutClearsAccountAfterArtifacts() async throws {
        let store = AccountStore(service: MemoryAccountStoreService())
        try await store.save(FixtureTiebaAPI.account)
        let cleaner = RecordingArtifactCleaner()
        let coordinator = LogoutCoordinator(accountStore: store, artifactCleaner: cleaner)

        try await coordinator.logOut()
        let persisted = try await store.load()
        XCTAssertNil(persisted)
        XCTAssertTrue(cleaner.didClear)
    }

    private static func session() -> URLSession {
        URLSession(configuration: sessionConfiguration())
    }

    private static func sessionConfiguration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [SecurityURLProtocol.self]
        return configuration
    }

    private static func makeVideoTemporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("TiebaPureVideoTests-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )
        return directory
    }

    private static func imagePipeline() -> TiebaImagePipeline {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [SecurityURLProtocol.self]
        configuration.urlCache = URLCache(
            memoryCapacity: 1 * 1_024 * 1_024,
            diskCapacity: 0,
            diskPath: nil
        )
        return TiebaImagePipeline(
            configuration: configuration,
            redirectScope: .publicHTTPS
        )
    }

    @MainActor
    private static func largePNGData() -> Data? {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 1_024, height: 768))
        return renderer.image { context in
            UIColor.systemBlue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 1_024, height: 768))
        }.pngData()
    }

    private static let onePixelPNGData = Data(base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="
    )!

    private static func waitForImageRequestStart() async throws {
        for _ in 0..<100 {
            if SecurityURLProtocol.startCount > 0 { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("Timed out waiting for image request to start")
    }

    private static func waitForImageRequestStop() async throws {
        for _ in 0..<100 {
            if SecurityURLProtocol.stopCount > 0 { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("Timed out waiting for image request cancellation")
    }

    private static func waitForImageWaiterCount(
        _ expectedCount: Int,
        pipeline: TiebaImagePipeline
    ) async throws {
        for _ in 0..<100 {
            if await pipeline.inFlightWaiterCountForTesting() == expectedCount { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("Timed out waiting for \(expectedCount) image waiters")
    }
}

private final class InMemoryKeychainSecurityOperations: KeychainSecurityOperating, @unchecked Sendable {
    enum Call: Equatable {
        case copy
        case update
        case add
        case delete
    }

    private let lock = NSLock()
    private var storedData: Data?
    private var recordedCalls: [Call] = []

    var calls: [Call] {
        lock.withLock { recordedCalls }
    }

    func copyMatching(
        _ query: CFDictionary,
        result: UnsafeMutablePointer<CFTypeRef?>?
    ) -> OSStatus {
        lock.withLock {
            recordedCalls.append(.copy)
            guard let storedData else { return errSecItemNotFound }
            result?.pointee = storedData as CFData
            return errSecSuccess
        }
    }

    func update(_ query: CFDictionary, attributes: CFDictionary) -> OSStatus {
        lock.withLock {
            recordedCalls.append(.update)
            guard storedData != nil else { return errSecItemNotFound }
            guard let data = (attributes as NSDictionary)[kSecValueData] as? Data else {
                return errSecParam
            }
            storedData = data
            return errSecSuccess
        }
    }

    func add(_ attributes: CFDictionary) -> OSStatus {
        lock.withLock {
            recordedCalls.append(.add)
            guard storedData == nil else { return errSecDuplicateItem }
            guard let data = (attributes as NSDictionary)[kSecValueData] as? Data else {
                return errSecParam
            }
            storedData = data
            return errSecSuccess
        }
    }

    func delete(_ query: CFDictionary) -> OSStatus {
        lock.withLock {
            recordedCalls.append(.delete)
            let status: OSStatus = storedData == nil ? errSecItemNotFound : errSecSuccess
            storedData = nil
            return status
        }
    }
}

@MainActor
private struct FailingArtifactCleaner: SessionArtifactCleaning {
    func clear() async throws { throw URLError(.cannotRemoveFile) }
}

@MainActor
private final class RecordingArtifactCleaner: SessionArtifactCleaning {
    private(set) var didClear = false
    func clear() async throws { didClear = true }
}

private final class SecurityURLProtocol: URLProtocol {
    struct Response: Sendable {
        var payload = Data()
        var chunks: [Data]?
        var mimeType = "application/octet-stream"
        var delay: TimeInterval = 0
        var chunkDelay: TimeInterval = 0
        var declaredContentLength: Int?
    }

    private struct Metrics: Sendable {
        var startCount = 0
        var stopCount = 0
        var url: URL?
        var method: String?
        var range: String?
    }

    private static let configured = OSAllocatedUnfairLock(initialState: Response())
    private static let metrics = OSAllocatedUnfairLock(initialState: Metrics())
    private let stateLock = NSLock()
    private var pendingItem: DispatchWorkItem?
    private var stopped = false

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    static var response: Response {
        get { configured.withLock { $0 } }
        set { configured.withLock { $0 = newValue } }
    }

    static var startCount: Int { metrics.withLock { $0.startCount } }
    static var stopCount: Int { metrics.withLock { $0.stopCount } }
    static var lastRequestURL: URL? { metrics.withLock { $0.url } }
    static var lastRequestMethod: String? { metrics.withLock { $0.method } }
    static var lastRangeHeader: String? { metrics.withLock { $0.range } }

    static func reset() {
        response = Response()
        metrics.withLock { $0 = Metrics() }
    }

    override func startLoading() {
        let stub = Self.response
        let request = request
        Self.metrics.withLock {
            $0.startCount += 1
            $0.url = request.url
            $0.method = request.httpMethod
            $0.range = request.value(forHTTPHeaderField: "Range")
        }
        let chunks = stub.chunks ?? [stub.payload]
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.isActive, let url = self.request.url else { return }
            var headers = ["Content-Type": stub.mimeType]
            if let declaredContentLength = stub.declaredContentLength {
                headers["Content-Length"] = "\(declaredContentLength)"
            }
            let response = HTTPURLResponse(
                url: url,
                statusCode: 200,
                httpVersion: nil,
                headerFields: headers
            )!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            self.deliver(chunks[...], interval: stub.chunkDelay)
        }
        schedule(item, after: stub.delay)
    }

    // Independent asyncAfter blocks can send the end of a response before
    // its header bytes. Keep at most one delayed delivery per request.
    private func deliver(_ chunks: ArraySlice<Data>, interval: TimeInterval) {
        var remaining = chunks
        while let chunk = remaining.popFirst() {
            guard isActive else { return }
            client?.urlProtocol(self, didLoad: chunk)
            if interval > 0, !remaining.isEmpty {
                schedule(DispatchWorkItem { [weak self, remaining] in
                    self?.deliver(remaining, interval: interval)
                }, after: interval)
                return
            }
        }
        if isActive { client?.urlProtocolDidFinishLoading(self) }
    }

    override func stopLoading() {
        Self.metrics.withLock { $0.stopCount += 1 }
        stateLock.lock()
        stopped = true
        let item = pendingItem
        pendingItem = nil
        stateLock.unlock()
        item?.cancel()
    }

    private var isActive: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return stopped == false
    }

    private func schedule(_ item: DispatchWorkItem, after delay: TimeInterval) {
        stateLock.lock()
        let shouldSchedule = stopped == false
        if shouldSchedule {
            pendingItem = item
        }
        stateLock.unlock()
        guard shouldSchedule else { return }
        DispatchQueue.global().asyncAfter(deadline: .now() + delay, execute: item)
    }
}

private actor ProgressRecorder {
    private var progress: [BoundedURLSessionProgress] = []
    private var positiveProgressWaiters: [CheckedContinuation<Void, Never>] = []

    func record(_ value: BoundedURLSessionProgress) {
        progress.append(value)
        guard value.receivedBytes > 0 else { return }
        let waiters = positiveProgressWaiters
        positiveProgressWaiters.removeAll()
        waiters.forEach { $0.resume() }
    }

    func values() -> [BoundedURLSessionProgress] {
        progress
    }

    func waitForPositiveProgress() async {
        guard progress.contains(where: { $0.receivedBytes > 0 }) == false else { return }
        await withCheckedContinuation { continuation in
            positiveProgressWaiters.append(continuation)
        }
    }
}

private actor ControlledSaveAccountStoreService: AccountStoreService {
    private var data: Data?
    private var pendingSave: (data: Data, continuation: CheckedContinuation<Void, Never>)?

    init(data: Data? = nil) {
        self.data = data
    }

    func loadData() async throws -> Data? { data }

    func saveData(_ data: Data) async throws {
        await withCheckedContinuation { continuation in
            pendingSave = (data, continuation)
        }
        self.data = data
    }

    func clearData() async throws {
        data = nil
    }

    func hasPendingSave() -> Bool {
        pendingSave != nil
    }

    func finishPendingSave() {
        guard let pendingSave else { return }
        self.pendingSave = nil
        pendingSave.continuation.resume()
    }
}
