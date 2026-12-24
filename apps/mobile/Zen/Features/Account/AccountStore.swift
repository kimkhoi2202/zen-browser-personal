import Foundation
import Observation
import UIKit
import ZenDesign
import ZenSync

/// A line about the person's sidebar edits, shown at the foot of the Spaces view.
struct SpacesNotice: Identifiable, Equatable {
    let id = UUID()
    var symbol: String
    var text: String
}

/// The Mozilla account sign-in and the last copy of what it synced.
///
/// Other devices' tabs are only read. The person's Zen sidebar (the `spaces` collection) can
/// also be changed from the Spaces view: each change is queued in `SpacesSyncEngine`, shown at
/// once, and uploaded shortly after, replayed on top of whatever the computer changed in the
/// meantime. A change the server or the engine refuses is undone on screen with a notice.
/// Send Tab goes through Firefox's command queue, not through synced data.
@MainActor
@Observable
final class AccountStore {
    private(set) var credentials: AccountCredentials?
    private(set) var snapshot: ZenSyncSnapshot?
    private(set) var isSyncing = false
    private(set) var syncError: String?
    /// The stored sign-in stopped working (password changed, device removed). Only signing in
    /// again fixes it.
    private(set) var needsSignInAgain = false
    /// Sidebar edits not yet on the server.
    private(set) var pendingEditCount = 0
    private(set) var isSavingEdits = false
    /// What happened to the last edits, when it needs saying.
    private(set) var spacesNotice: SpacesNotice?

    @ObservationIgnored private let cacheURL: URL
    @ObservationIgnored private let spacesDirectory: URL
    @ObservationIgnored private var spacesEngine: SpacesSyncEngine?
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var noticeTask: Task<Void, Never>?

    var isSignedIn: Bool { credentials != nil }

    init() {
        let support = (try? FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        )) ?? FileManager.default.temporaryDirectory
        cacheURL = support.appendingPathComponent("synced-spaces.json")
        spacesDirectory = support.appendingPathComponent("zen-spaces-sync", isDirectory: true)

        credentials = CredentialStore.load()
        if credentials != nil,
           let data = try? Data(contentsOf: cacheURL),
           let cached = try? JSONDecoder().decode(ZenSyncSnapshot.self, from: data) {
            // Shown at once on launch; a fresh copy replaces it when the sync finishes.
            snapshot = cached
        }
        if let engine = engine() {
            // Edits made before the app was last closed are still waiting: show them as made.
            // This reads the phone's own files only; the account is not contacted.
            Task { [weak self] in
                let pending = await engine.pendingEdits.count
                guard pending > 0, await engine.hasRecords else { return }
                let preview = await engine.snapshot()
                self?.pendingEditCount = pending
                self?.snapshot?.spaces = preview
            }
        }
    }

    /// The engine for the signed-in account, made on first use.
    private func engine() -> SpacesSyncEngine? {
        guard let credentials else { return nil }
        if let spacesEngine { return spacesEngine }
        let engine = SpacesSyncEngine(directory: spacesDirectory, credentials: credentials)
        spacesEngine = engine
        return engine
    }

    func completeSignIn(_ pending: PendingSignIn, code: String, state: String) async throws {
        let fresh = try await MozillaOAuth.complete(pending, code: code, state: state)
        try CredentialStore.save(fresh)
        let previous = credentials
        credentials = fresh
        // The engine holds the sign-in it was made with. Signing in again (an expired sign-in)
        // keeps its files; a different account starts from nothing.
        if let engine = spacesEngine, previous?.email != fresh.email {
            await engine.eraseLocalData()
            try? FileManager.default.removeItem(at: spacesDirectory)
            pendingEditCount = 0
        }
        spacesEngine = nil
        needsSignInAgain = false
        syncError = nil
        await sync()
    }

    /// Reads the account, and uploads any sidebar edits still waiting.
    func sync() async {
        guard let credentials, let engine = engine(), !isSyncing else { return }
        isSyncing = true
        defer { isSyncing = false }
        do {
            let result = try await ZenSyncClient(credentials: credentials).fetch(spaces: engine)
            let fresh = result.snapshot
            snapshot = fresh
            syncError = nil
            needsSignInAgain = false
            pendingEditCount = await engine.pendingEdits.count
            if let report = result.spacesReport {
                announce(report)
            } else if let error = result.spacesError {
                await handleSaveFailure(error, engine: engine)
            }
            if let data = try? JSONEncoder().encode(fresh) {
                try? data.write(to: cacheURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            }
        } catch ZenSyncError.authenticationExpired {
            needsSignInAgain = true
            syncError = ZenSyncError.authenticationExpired.errorDescription
        } catch is CancellationError {
            // The screen that asked went away. Nothing to report.
        } catch let error as URLError where error.code == .cancelled {
        } catch {
            syncError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    /// Syncs unless the copy on hand is recent, so opening the app twice in a minute is free.
    /// Edits still waiting from before always go up.
    func syncIfStale(after interval: TimeInterval = 300) async {
        guard isSignedIn else { return }
        if pendingEditCount == 0, let last = snapshot?.fetchedAt, Date.now.timeIntervalSince(last) < interval { return }
        await sync()
    }

    // MARK: Sidebar edits

    /// Whether the sidebar can be changed from here: signed in, with Spaces read at least once.
    var canEditSpaces: Bool {
        isSignedIn && !needsSignInAgain && !(snapshot?.spaces.spaces.isEmpty ?? true)
    }

    /// Applies an edit on screen at once and uploads it shortly after. Edits made in quick
    /// succession (a drag, then another) go up together.
    func edit(_ edit: SpacesEdit) {
        guard let engine = engine() else { return }
        Task {
            do {
                let preview = try await engine.enqueue(edit)
                zenAnimate(ZenMotion.move()) { snapshot?.spaces = preview }
                pendingEditCount = await engine.pendingEdits.count
                scheduleSave()
            } catch {
                ZenHaptics.select()
                show(SpacesNotice(symbol: "exclamationmark.circle", text: Self.message(for: error)))
            }
        }
    }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(800))
            guard !Task.isCancelled else { return }
            await self?.saveEdits()
        }
    }

    /// Uploads the waiting edits. Reading the account is part of it: the edits are replayed on
    /// top of what the server holds now.
    private func saveEdits() async {
        guard let engine = engine(), pendingEditCount > 0 else { return }
        guard !isSyncing, !isSavingEdits else {
            // A sync in progress uploads them; one more pass afterwards catches late edits.
            scheduleSave()
            return
        }
        isSavingEdits = true
        defer { isSavingEdits = false }
        do {
            let report = try await engine.sync()
            zenAnimate(ZenMotion.move()) { snapshot?.spaces = report.snapshot }
            pendingEditCount = report.pendingEdits
            announce(report)
        } catch {
            await handleSaveFailure(error, engine: engine)
        }
    }

    /// Says which edits were set aside because the computer changed the same thing first.
    private func announce(_ report: SpacesSyncReport) {
        guard let first = report.dropped.first else { return }
        let text = report.dropped.count == 1
            ? "\(first.edit.summary) didn’t apply: \(first.reason)."
            : "\(report.dropped.count) changes didn’t apply: \(first.reason)."
        show(SpacesNotice(symbol: "arrow.uturn.backward.circle", text: text))
    }

    /// A failure that can pass (no connection, a busy server, an expired sign-in) keeps the
    /// edits and their look; anything else undoes them on screen and says why.
    private func handleSaveFailure(_ error: any Error, engine: SpacesSyncEngine) async {
        pendingEditCount = await engine.pendingEdits.count
        if Self.isTransient(error) {
            if case ZenSyncError.authenticationExpired = error { needsSignInAgain = true }
            show(SpacesNotice(symbol: "icloud.slash", text: "Saved on this phone. It reaches your computer at the next sync."))
            return
        }
        if !(error is SpacesWriteRefusal) {
            // The server refused the records themselves: replaying them would fail the same way.
            _ = await engine.discardPendingEdits()
        }
        let restored = await engine.snapshot()
        zenAnimate(ZenMotion.move()) { snapshot?.spaces = restored }
        pendingEditCount = await engine.pendingEdits.count
        ZenHaptics.select()
        show(SpacesNotice(symbol: "arrow.uturn.backward.circle", text: "Change undone. \(Self.message(for: error))"))
    }

    private static func isTransient(_ error: any Error) -> Bool {
        switch error {
        case is URLError, is CancellationError:
            return true
        case SyncStorageError.backoff, SyncStorageError.unauthorized, SpacesWriteRefusal.keptConflicting:
            return true
        case SyncStorageError.http(let status):
            return status >= 500
        case ZenSyncError.authenticationExpired:
            return true
        default:
            return false
        }
    }

    private static func message(for error: any Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }

    private func show(_ notice: SpacesNotice) {
        noticeTask?.cancel()
        zenAnimate(ZenMotion.enter(ZenMotion.Duration.popover)) { spacesNotice = notice }
        UIAccessibility.post(notification: .announcement, argument: notice.text)
        let seconds = max(2.8, Double(notice.text.split(separator: " ").count) / 3.3 + 1.4)
        noticeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.dismissSpacesNotice()
        }
    }

    func dismissSpacesNotice() {
        noticeTask?.cancel()
        guard spacesNotice != nil else { return }
        zenAnimate(ZenMotion.exit(ZenMotion.Duration.popoverExit)) { spacesNotice = nil }
    }

    // MARK: Send Tab

    /// Sends a page to the computer used most recently and returns that computer's name.
    func send(url: URL, title: String) async throws -> String {
        guard let credentials else { throw SendError.signedOut }
        let client = SendTabClient(credentials: credentials)
        do {
            let targets = try await client.targets()
            // A computer first: that is where the person continues. Any browser otherwise.
            guard let target = targets.first(where: { !$0.isMobile }) ?? targets.first else {
                throw SendError.noComputer
            }
            try await client.send(url: url, title: title, to: target, deviceName: "Zen on iPhone")
            return target.name
        } catch ZenSyncError.authenticationExpired {
            needsSignInAgain = true
            throw ZenSyncError.authenticationExpired
        }
    }

    enum SendError: LocalizedError {
        case signedOut, noComputer

        var errorDescription: String? {
            switch self {
            case .signedOut: "Sign in to sync to send tabs to your computer."
            case .noComputer: "No computer on your Mozilla account can receive tabs. Open Zen on your computer and try again."
            }
        }
    }

    func signOut() async {
        guard let old = credentials else { return }
        credentials = nil
        snapshot = nil
        syncError = nil
        needsSignInAgain = false
        saveTask?.cancel()
        pendingEditCount = 0
        spacesNotice = nil
        CredentialStore.delete()
        try? FileManager.default.removeItem(at: cacheURL)
        // The phone's copy of the sidebar, its waiting edits and its backups go with the account.
        if let engine = spacesEngine { await engine.eraseLocalData() }
        spacesEngine = nil
        try? FileManager.default.removeItem(at: spacesDirectory)
        await MozillaOAuth.revoke(old)
    }
}
