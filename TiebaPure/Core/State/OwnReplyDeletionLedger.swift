import Combine
import Foundation

/// Reply feeds can still include a recently deleted row. Share progress and
/// confirmed deletions across screens, scoped to the author of the reply.
@MainActor
final class OwnReplyDeletionLedger: ObservableObject {
    enum Status: Equatable {
        case deleting
        case needsRefresh(UUID)
        case deleted
    }

    private struct Key: Hashable {
        let accountID: String
        let replyID: UInt64
    }

    @Published private var states: [Key: Status] = [:]
    private var completed: [Key] = []
    private let capacity: Int

    init(capacity: Int = 200) {
        self.capacity = max(capacity, 1)
    }

    func status(accountID: String, replyID: UInt64) -> Status? {
        states[Key(accountID: accountID, replyID: replyID)]
    }

    func perform(accountID: String, replyID: UInt64, operation: () async throws -> Void) async throws {
        let key = Key(accountID: accountID, replyID: replyID)
        guard replyID > 0 else { throw UserProfileMutationError.invalidReplyID }
        guard states[key] == nil else { throw ContentSubmissionCoordinatorError.operationInProgress }
        states[key] = .deleting
        do {
            try await operation()
            finish(key, status: .deleted)
        } catch {
            if error as? UserProfileMutationError == .outcomeUnknown {
                finish(key, status: .needsRefresh(UUID()))
            } else {
                states[key] = nil
            }
            throw error
        }
    }

    /// Take the snapshot before a read. A read already in progress when the
    /// delete became uncertain cannot unlock another attempt.
    func pendingChecks(accountID: String) -> [UInt64: UUID] {
        var checks: [UInt64: UUID] = [:]
        for (key, status) in states where key.accountID == accountID {
            if case let .needsRefresh(token) = status { checks[key.replyID] = token }
        }
        return checks
    }

    func visibleReplies(_ replies: [OwnReply], accountID: String, checking pending: [UInt64: UUID]) -> [OwnReply] {
        replies.filter { reply in
            let key = Key(accountID: accountID, replyID: reply.id)
            if let token = pending[reply.id], states[key] == .needsRefresh(token) {
                states[key] = nil
                completed.removeAll { $0 == key }
            }
            return states[key] != .deleted
        }
    }

    private func finish(_ key: Key, status: Status) {
        completed.append(key)
        if completed.count > capacity {
            states[completed.removeFirst()] = nil
        }
        states[key] = status
    }
}

extension AppEnvironment {
    func deleteOwnReply(_ reply: OwnReply, account: Account) async throws {
        try UserProfileRequestFactory.validateReplyDeletionTarget(reply)
        try await ownReplyDeletions.perform(accountID: account.id, replyID: reply.id) {
            try await contentSubmissionCoordinator.performAccountWrite(
                account: account,
                target: .deleteReply(reply.id),
                coalescesConcurrentCalls: true
            ) { [accountStore, api] in
                try Task.checkCancellation()
                guard try await accountStore.load()?.sessionIdentity == account.sessionIdentity else {
                    throw ContentSubmissionCoordinatorError.sessionTransition
                }
                try Task.checkCancellation()
                try await api.deleteOwnReply(account: account, reply: reply)
            }
        }
    }
}
