import Foundation
import HorizontalProjectIO
import SwiftUI

/// What a project's parts are checked against: the project pool's files, the
/// parts the design uses and where, and the pools the project draws from.
struct HorizontalPartLibraryInputs: Equatable {
    var poolURL: URL?
    var files: [String: Data]
    var references: [String: [String]]
    var partIDs: [String]
    var isReadOnly: Bool
}

/// The project's parts against the pools they came from, kept current for a
/// document so it can say when they fall behind, as Horizon's project window
/// shows its pool cache status ("3 out of date") and its editors say "Pool
/// has changed". The Parts pane, the updates sheet and the document's info
/// bar all read this one review.
///
/// A review after an edit reuses the pools' cached scan: an edit changes the
/// project, not the pools. A pool item saved, a pool registered or Check
/// Again scan the pools afresh.
///
/// The pools the parts came from are watched while the document is open
/// (`HorizontalPoolWatcher`), so a `git pull` in one of them, or Horizon
/// saving an item there, is reviewed once the pool's folder is quiet, and
/// the info bar says what fell behind without anyone asking.
@MainActor
@Observable
final class HorizontalPartLibraryMonitor {
    private(set) var review: HorizontalPoolCacheReview?
    private(set) var isChecking = false
    var error: String?
    /// Which pool to take a part from where nothing records it, chosen in the
    /// updates sheet.
    private(set) var sourceOverrides: [String: URL] = [:]
    /// The parts the info bar named when it was last dismissed; it comes back
    /// when that changes.
    private var dismissedSignature: String?

    @ObservationIgnored private var inputs: HorizontalPartLibraryInputs?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var registryChanges: HorizontalOwnedTask?
    /// The source pools watched for the inputs last checked, by canonical
    /// path, and what keeps them watched.
    @ObservationIgnored private var watchedPoolPaths = Set<String>()
    @ObservationIgnored private var poolLease: HorizontalPoolWatcher.Lease?
    @ObservationIgnored private var poolFileChanges: HorizontalNotificationObserver?

    init() {
        // Something outside the app wrote one of the pools the parts came
        // from. The watcher has read the pool again, so its scan is fresh.
        poolFileChanges = HorizontalNotificationObserver(HorizontalPoolWatcher.filesDidChangeNotification) { [weak self] notification in
                let paths = (notification.userInfo?[HorizontalPoolLibrary.poolURLsKey] as? [URL] ?? []).map(\.path)
                Task { @MainActor in self?.poolFilesChanged(paths) }
            }
        // A pool registered or taken away changes where parts can come from.
        registryChanges = HorizontalOwnedTask(Task { [weak self] in
            // The first is what the registry holds now, which is no change.
            for await _ in Observations({ HorizontalPoolRegistry.shared.pools }).dropFirst() {
                self?.recheck()
            }
        })
    }

    /// Checks again for new inputs, after a moment, so a run of edits checks
    /// once. The same inputs check nothing.
    func update(_ newInputs: HorizontalPartLibraryInputs) {
        guard newInputs != inputs else { return }
        inputs = newInputs
        check(rescanningPools: false, after: .milliseconds(600))
    }

    /// Checks the same inputs again, scanning the pools afresh: something in
    /// them may have changed on disk.
    func recheck() {
        check(rescanningPools: true, after: .zero)
    }

    private func poolFilesChanged(_ paths: [String]) {
        guard paths.contains(where: watchedPoolPaths.contains) else { return }
        check(rescanningPools: false, after: .zero)
    }

    /// Keeps `pools` watched, and no others. The project's own pool isn't
    /// one of them: the document writes it, and the project's files are
    /// watched as a whole.
    private func watch(_ pools: [URL], besides projectPool: URL?) {
        let own = projectPool.map { HorizontalPoolLibrary.canonicalURL($0).path }
        var urls = [String: URL]()
        for pool in pools.map(HorizontalPoolLibrary.canonicalURL) where pool.path != own {
            urls[pool.path] = pool
        }
        guard Set(urls.keys) != watchedPoolPaths else { return }
        watchedPoolPaths = Set(urls.keys)
        poolLease?.release()
        poolLease = urls.isEmpty ? nil : HorizontalPoolWatcher.shared.watch(Array(urls.values))
    }

    /// Takes the part from `url` where nothing records which pool it came from.
    func chooseSource(_ partID: String, url: URL) throws {
        guard HorizontalPoolRegistry.shared.addPool(at: url) else {
            throw HorizontalDispatchError.failed("Choose a library folder containing pool.json.")
        }
        sourceOverrides[partID] = url.standardizedFileURL
        recheck()
    }

    /// The parts the info bar is about: out of date, or edited here with
    /// the edits not in their pools. A part no attached pool has is not
    /// one of them: nothing about it changes, and the Parts pane says so
    /// on its row.
    var noticeSignature: String {
        review.map(Self.noticeSignature(for:)) ?? ""
    }

    nonisolated static func noticeSignature(for review: HorizontalPoolCacheReview) -> String {
        (review.outdatedInUse.map { "u:\($0.id)" } + review.editedInUse.map { "e:\($0.id)" }).sorted().joined(separator: ",")
    }

    /// The info bar is only about edits made here that a pool can take: its
    /// button offers the copy, where otherwise it offers the updates.
    var noticeOffersPoolCopy: Bool {
        guard let review else { return false }
        return review.outdatedInUse.isEmpty && review.editedInUse.contains(where: \.canCopyToPool)
    }

    /// Never while the app is read-only: nothing the bar offers can be done.
    var showsNotice: Bool {
        guard inputs?.isReadOnly != true else { return false }
        let signature = noticeSignature
        return !signature.isEmpty && signature != dismissedSignature
    }

    func dismissNotice() {
        dismissedSignature = noticeSignature
    }

    /// The info bar's sentence: how many are behind, and how many have edits
    /// their pools lack, naming the parts' references while there are few.
    var noticeText: String {
        review.map(Self.noticeText(for:)) ?? ""
    }

    nonisolated static func noticeText(for review: HorizontalPoolCacheReview) -> String {
        func describe(_ parts: [HorizontalPartLibraryReview], _ singular: String, _ plural: String) -> String? {
            guard !parts.isEmpty else { return nil }
            let references = parts.flatMap(\.references).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            let named = references.count <= 4 ? " (\(references.joined(separator: ", ")))" : ""
            return "\(parts.count) \(parts.count == 1 ? singular : plural)\(named)"
        }
        return [describe(review.outdatedInUse, "part is out of date with its pool", "parts are out of date with their pools"),
                describe(review.editedInUse, "part has edits its pool doesn't have", "parts have edits their pools don't have")]
            .compactMap { $0 }.joined(separator: "; ")
    }

    private func check(rescanningPools: Bool, after delay: Duration) {
        task?.cancel()
        guard let inputs, let poolURL = inputs.poolURL, !inputs.files.isEmpty || inputs.isReadOnly else {
            review = nil
            watch([], besides: nil)
            return
        }
        let overrides = sourceOverrides
        task = Task { [weak self] in
            if delay > .zero {
                try? await Task.sleep(for: delay)
            }
            guard !Task.isCancelled, let self else { return }
            self.isChecking = true
            defer { self.isChecking = false }
            let pools = HorizontalPoolLibrary.editorPoolURLs(forPoolRoot: poolURL)
            self.watch(pools + overrides.values.flatMap { [$0] + HorizontalPoolLibrary.includedPoolURLs(for: $0) }, besides: poolURL)
            do {
                let result = try await Task.detached(priority: .utility) {
                    if rescanningPools { HorizontalPoolLibrary.invalidateCache() }
                    let files = try inputs.files.isEmpty && inputs.isReadOnly
                        ? HorizontalPoolCacheUpdater.filesOnDisk(in: poolURL) : inputs.files
                    return try HorizontalPoolCacheUpdater.review(poolURL: poolURL, files: files, sourcePools: pools,
                                                                  partIDs: inputs.partIDs, references: inputs.references,
                                                                  sourceOverrides: overrides)
                }.value
                guard !Task.isCancelled else { return }
                self.review = result
            } catch {
                guard !Task.isCancelled else { return }
                self.review = nil
                self.error = HorizontalCanvasProjectEdit.message(for: error)
            }
        }
    }
}

/// Horizon's info bar for a pool cache that has fallen behind: what is out
/// of date, and a way to the updates sheet. Edits made
/// in the project that its pools don't have are named too, and where they
/// are all there is, the button offers to copy them to the pool.
struct HorizontalPartLibraryNotice: View {
    var library: HorizontalPartLibraryMonitor
    var onReview: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: library.noticeOffersPoolCopy ? "arrow.up.circle.fill" : "arrow.triangle.2.circlepath.circle.fill")
                .foregroundStyle(.orange)
            Text(library.noticeText)
                .font(.callout)
                .lineLimit(2)
            Button(library.noticeOffersPoolCopy ? "Copy to Pool…" : "Review Updates…", action: onReview)
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            Button("Dismiss") { library.dismissNotice() }
                .controlSize(.small)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.regularMaterial, in: Capsule())
        .shadow(radius: 4, y: 1)
    }
}
