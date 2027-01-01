import Foundation

struct Forum: Identifiable, Equatable, Codable, Sendable {
    var id: Int64
    var name: String
    var displayName: String
    var avatarURL: URL?
    var memberCount: Int
    var threadCount: Int
}

/// The signed-in account's standing inside one followed forum.
///
/// The followed-forum guide endpoint reports both values per forum, so the
/// hub can show them without one level request per forum. Kept out of `Forum`
/// itself: the forum list itself still comes from the avatar-carrying endpoint,
/// and a status that failed to load must not invent a forum.
struct FollowedForumStatus: Equatable, Sendable, Identifiable {
    var forumID: Int64
    /// The account's membership level in this forum (0 when unreported).
    var level: Int
    /// Whether the account has already checked in today.
    var isSignedToday: Bool
    /// The forum's avatar. The guide payload carries it and the mapper used to
    /// discard it; the profile's followed-forum rows need it to show a real
    /// image instead of an initial.
    var avatarURL: URL? = nil

    var id: Int64 { forumID }
}

/// Forum avatars by forum ID, filled by the account-scoped endpoints that carry
/// one: `/c/f/forum/getforumlist` (full forum records) and
/// `/c/f/forum/forumGuide` (per-forum guide rows).
///
/// Public forum icons shared by the guide, followed list and profile pages.
/// Never retain a login token. Only a successful full-list read suppresses retries.
final class ForumAvatarIndex: @unchecked Sendable {
    static let shared = ForumAvatarIndex()

    private let lock = NSLock()
    private var urlsByForumID: [Int64: URL] = [:]
    private var inFlight: Set<String> = []
    private var lastSuccess: (accountID: String, at: Date)?
    private let capacity = 1_024

    func url(for forumID: Int64) -> URL? {
        lock.lock()
        defer { lock.unlock() }
        return urlsByForumID[forumID]
    }

    /// Every known avatar, for a view to publish as its own state.
    var snapshot: [Int64: URL] {
        lock.lock()
        defer { lock.unlock() }
        return urlsByForumID
    }

    /// True only when the index actually holds at least one avatar.
    ///
    /// Deliberately not "an endpoint answered": a guide page whose rows all
    /// failed to parse would otherwise look loaded, and the full followed-forum
    /// list — which carries the same avatars in a different shape — would never
    /// be tried, leaving the profile on initial letters forever.
    var hasData: Bool {
        lock.lock()
        defer { lock.unlock() }
        return urlsByForumID.isEmpty == false
    }

    @MainActor
    func fillMissing(
        forumIDs: [Int64],
        accountID: String,
        now: Date = Date(),
        fetch: () async throws -> [Forum]
    ) async {
        guard !Task.isCancelled, !accountID.isEmpty else { return }
        let shouldFetch = lock.withLock {
            guard forumIDs.contains(where: { $0 > 0 && urlsByForumID[$0] == nil }) else { return false }
            if let lastSuccess, lastSuccess.accountID == accountID,
               (0..<300).contains(now.timeIntervalSince(lastSuccess.at)) {
                return false
            }
            return inFlight.insert(accountID).inserted
        }
        guard shouldFetch else { return }
        defer { lock.withLock { _ = inFlight.remove(accountID) } }
        guard let forums = try? await fetch(), !Task.isCancelled else { return }
        store(forums: forums)
        lock.withLock { lastSuccess = (accountID, now) }
    }

    @discardableResult
    func store(forums: [Forum]) -> Int {
        store(urls: forums.compactMap { forum in
            forum.avatarURL.map { (forum.id, $0) }
        })
    }

    @discardableResult
    func store(statuses: [FollowedForumStatus]) -> Int {
        store(urls: statuses.compactMap { status in
            status.avatarURL.map { (status.forumID, $0) }
        })
    }

    private func store(urls: [(Int64, URL)]) -> Int {
        lock.lock()
        defer { lock.unlock() }
        var stored = 0
        for (forumID, url) in urls where forumID > 0 {
            if urlsByForumID.count >= capacity, urlsByForumID[forumID] == nil,
               let evicted = urlsByForumID.keys.first {
                urlsByForumID.removeValue(forKey: evicted)
            }
            urlsByForumID[forumID] = url
            stored += 1
        }
        return stored
    }
}
