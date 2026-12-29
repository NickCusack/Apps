import Foundation
import Photos
import SwiftUI

// Decisions are local to this app. Keeping never modifies the Photos library.
enum Choice: String, Codable { case keep, delete }
struct Decision: Codable, Identifiable {
    let id: String
    let choice: Choice
}

enum MediaFilter: String, CaseIterable, Identifiable, Codable {
    case similar = "Similar photos", duplicates = "Exact duplicates", bursts = "Bursts"
    case text = "All readable text", large = "Large files"
    case notes = "Notes", documents = "Documents", receipts = "Receipts", boards = "Whiteboards"
    static let textFilters: [Self] = [.text, .notes, .documents, .receipts, .boards]
    var needsScan: Bool { Self.textFilters.contains(self) || [.similar, .duplicates, .large].contains(self) }
    case all = "All media", photos = "Photos", videos = "Videos", screenshots = "Screenshots"
    case recordings = "Screen recordings", selfies = "Selfies", live = "Live Photos"
    case favorites = "Favourites", recent = "Last 30 days", album = "Album"
    var id: String { rawValue }
}

enum ReviewOrder: String, CaseIterable, Identifiable, Codable {
    case newest = "Newest first", oldest = "Oldest first", shuffle = "Shuffle"
    var id: String { rawValue }
}

struct AlbumInfo: Identifiable {
    let id: String
    let name: String
}

private struct SavedState: Codable {
    var sessions: [Session]? = nil
    var history: [Decision] = []
    var filter: MediaFilter = .all
    var order: ReviewOrder = .newest
    var year: Int? = nil
    var month: Int? = nil
    var albumID: String? = nil
}

@MainActor
final class LibraryModel: NSObject, ObservableObject, PHPhotoLibraryChangeObserver {
    @Published private(set) var authorization = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    @Published private(set) var deck: [PHAsset] = []
    @Published private(set) var years: [Int] = []
    @Published private(set) var albums: [AlbumInfo] = []
    @Published private(set) var history: [Decision] = []
    @Published private(set) var reviewed: [String: Choice] = [:]
    @Published private(set) var cursor = 0
    @Published private(set) var deleting = false
    @Published var notice: String?
    @Published private(set) var lastDeletionCount: Int? = nil
    @Published var filter: MediaFilter = .all { didSet { settingsChanged(previous: oldValue) } }
    @Published var order: ReviewOrder = .newest { didSet { settingsChanged() } }
    @Published var year: Int? = nil { didSet { settingsChanged() } }
    @Published var month: Int? = nil { didSet { settingsChanged() } }
    @Published var albumID: String? = nil { didSet { settingsChanged() } }

    @Published private(set) var sessions = [Session()]
    @Published private(set) var sizes = [String: Int64]()
    @Published private(set) var unavailable = Set<String>()
    @Published private(set) var scanProgress: Double?
    @Published private(set) var scanNote = ""
    @Published private(set) var reviewedInDeck = 0
    @Published private(set) var pendingIDs = [String]()
    @Published private(set) var pendingBytes: Int64 = 0
    private var pending = Set<String>()
    private var results = [MediaFilter: ScanResult]()
    private var scanTask: Task<Void, Never>?
    private var loadTask: Task<Void, Never>?
    @Published private(set) var loading = false
    @Published private(set) var scanCancelled = false
    private var completed = Set<MediaFilter>()
    private var allAssets: [PHAsset] = []
    private var byID: [String: PHAsset] = [:]
    private var restoring = true
    private var loaded = false
    private let stateURL: URL
    private let writer = DispatchQueue(label: "SwipeClean.review.writer", qos: .userInitiated)
    private var queuedSizeTask: Task<Void, Never>?

    private func sizePendingItems() {
        guard queuedSizeTask == nil else { return }
        queuedSizeTask = Task { [weak self] in
            guard let self else { return }
            await self.measureQueue()
            self.queuedSizeTask = nil
        }
    }

    func flushWrites() { writer.sync {} }

    override init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        stateURL = base.appendingPathComponent("SwipeClean", isDirectory: true).appendingPathComponent("review.json")
        super.init()
        if let data = try? Data(contentsOf: stateURL), let saved = try? JSONDecoder().decode(SavedState.self, from: data) {
            if let previous = saved.sessions, !previous.isEmpty { sessions = previous }
            history = saved.history
            reviewed = Dictionary(saved.history.map { ($0.id, $0.choice) }, uniquingKeysWith: { _, latest in latest })
            filter = saved.filter; order = saved.order; year = saved.year; month = saved.month; albumID = saved.albumID
        }
        restoring = false
        updateCounts()
        PHPhotoLibrary.shared().register(self)
    }

    deinit { PHPhotoLibrary.shared().unregisterChangeObserver(self) }

    nonisolated func photoLibraryDidChange(_ changeInstance: PHChange) {
        Task { @MainActor [weak self] in
            guard let self, !self.deleting else { return }
            self.refreshAuthorization(force: true)
        }
    }

    var hasAccess: Bool { authorization == .authorized || authorization == .limited }
    var current: PHAsset? { cursor < deck.count ? deck[cursor] : nil }

    var pendingAssets: [PHAsset] { pendingIDs.compactMap { byID[$0] } }
    var deletableAssets: [PHAsset] { pendingAssets.filter { $0.canPerform(.delete) } }
    var keptCount: Int { reviewed.count - pendingIDs.count }
    var lifetime: Session {
        sessions.reduce(into: Session()) { total, session in
            total.count += session.count
            total.bytes += session.bytes
            total.unknown += session.unknown
        }
    }

    func newSession() {
        guard !deleting else { return }
        sessions.append(Session())
        persist()
    }

    private func updateCounts() {
        pendingIDs = history.filter { $0.choice == .delete }.map(\.id)
        pending = Set(pendingIDs)
        pendingBytes = pending.reduce(Int64(0)) { $0 + (sizes[$1] ?? 0) }
        reviewedInDeck = deck.reduce(0) { $0 + (reviewed[$1.localIdentifier] == nil ? 0 : 1) }
    }

    func readSize(_ asset: PHAsset) async {
        let id = asset.localIdentifier
        guard sizes[id] == nil, !unavailable.contains(id) else { return }
        let measurement = await measure(asset)
        guard !Task.isCancelled, byID[id] === asset, sizes[id] == nil else { return }
        if let measurement {
            sizes[id] = measurement.bytes
            if pending.contains(id) { pendingBytes += measurement.bytes }
        } else { unavailable.insert(id) }
    }

    func measureQueue() async {
        while !Task.isCancelled {
            let batch = pendingAssets.filter { sizes[$0.localIdentifier] == nil && !unavailable.contains($0.localIdentifier) }
            if batch.isEmpty { break }
            for asset in batch {
                if Task.isCancelled { return }
                if pending.contains(asset.localIdentifier) { await readSize(asset) }
            }
        }
    }

    func browse(_ index: Int) {
        guard deck.indices.contains(index), !deleting else { return }
        cursor = index
    }

    var comparison: [PHAsset] {
        guard let current else { return [] }
        let id = current.localIdentifier
        let related = results[filter]?.peers ?? results[.similar]?.peers ?? [:]
        if let neighbors = related[id], let first = neighbors.first {
            let group = Set([id, first] + neighbors + (related[first] ?? []))
            return deck.filter { group.contains($0.localIdentifier) }
        }
        if let burst = current.burstIdentifier { return deck.filter { $0.burstIdentifier == burst } }
        return Array(deck[max(0, cursor - 5)..<min(deck.count, cursor + 7)])
    }

    func keepSelected(_ ids: Set<String>) {
        guard !deleting else { return }
        for asset in deck where ids.contains(asset.localIdentifier) && reviewed[asset.localIdentifier] == nil {
            history.append(Decision(id: asset.localIdentifier, choice: .keep))
            reviewed[asset.localIdentifier] = .keep
            reviewedInDeck += 1
        }
        advance()
        persist()
    }

    func cancelScan() {
        scanTask?.cancel()
        scanTask = nil
        scanProgress = nil
        scanCancelled = true
    }

    func scan() {
        guard filter.needsScan, loaded, !loading, hasAccess, scanTask == nil,
              !completed.contains(filter) else { return }
        let kind = filter
        let assets = allAssets
        scanCancelled = false
        scanProgress = 0
        scanNote = ""
        scanTask = Task { [weak self] in
            let output = await LocalScan.run(assets, filter: kind) { [weak self] done, partial in
                guard let self, !Task.isCancelled else { return }
                self.scanProgress = Double(done) / Double(max(1, assets.count))
                self.publish(partial, kind: kind, finished: false)
            }
            guard let self, !Task.isCancelled else { return }
            self.publish(output, kind: kind, finished: true)
            self.scanProgress = nil
            self.scanTask = nil
        }
    }

    // A single OCR pass populates every text category. Partial snapshots remain
    // browsable after cancellation but never count as a completed scan.
    private func publish(_ output: ScanResult, kind: MediaFilter, finished: Bool) {
        let previousCount = results[filter]?.matches.count ?? 0
        let categories = MediaFilter.textFilters.contains(kind) ? MediaFilter.textFilters : [kind]
        for category in categories {
            if category == kind && !MediaFilter.textFilters.contains(kind) {
                results[category] = output
            } else {
                var subset = ScanResult()
                subset.matches = output.textMatches[category] ?? []
                subset.skipped = output.skipped
                results[category] = subset
            }
            if finished { completed.insert(category) }
        }
        if finished {
            sizes.merge(output.sizes) { _, new in new }
            scanNote = "\(output.skipped) unavailable"
        }
        if finished || (results[filter]?.matches.count ?? 0) != previousCount {
            rebuild(preserveShuffle: true, preserveSelection: true)
        }
    }

    var total: Int { deck.count }

    func requestAccess() {
        PHPhotoLibrary.requestAuthorization(for: .readWrite) { _ in
            Task { @MainActor [weak self] in self?.refreshAuthorization(force: true) }
        }
    }

    func refreshAuthorization(force: Bool = false) {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        let changed = authorization != status
        authorization = status
        guard hasAccess else {
            queuedSizeTask?.cancel()
            loadTask?.cancel(); loading = false; cancelScan(); completed.removeAll(); results = [:]; sizes = [:]; unavailable = []
            allAssets = []; byID = [:]; deck = []; cursor = 0; loaded = false
            return
        }
        if changed || force || !loaded { reload() }
    }

    private func reload() {
        loadTask?.cancel()
        cancelScan()
        scanCancelled = false
        loading = true
        loadTask = Task { [weak self] in
            let snapshot = await Self.fetchLibrary()
            guard let self, !Task.isCancelled else { return }
            self.loading = false
            self.apply(snapshot)
        }
    }

    private struct Snapshot {
        var assets: [PHAsset] = []
        var selfies = Set<String>()
        var albums: [AlbumInfo] = []
        var years: [Int] = []
    }

    nonisolated private static func fetchLibrary() async -> Snapshot {
        let options = PHFetchOptions()
        options.includeAllBurstAssets = true
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        let result = PHAsset.fetchAssets(with: options)
        var assets: [PHAsset] = []
        result.enumerateObjects { asset, _, _ in
            if asset.mediaType == .image || asset.mediaType == .video { assets.append(asset) }
        }
        var snapshot = Snapshot(assets: assets)
        let calendar = Calendar.current
        snapshot.years = Array(Set(assets.compactMap { $0.creationDate.map { calendar.component(.year, from: $0) } })).sorted(by: >)
        let collections = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: nil)
        var found: [AlbumInfo] = []
        collections.enumerateObjects { collection, _, _ in
            found.append(AlbumInfo(id: collection.localIdentifier, name: collection.localizedTitle ?? "Untitled album"))
        }

        let selfieCollections = PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: .smartAlbumSelfPortraits, options: nil)
        selfieCollections.enumerateObjects { collection, _, _ in
            PHAsset.fetchAssets(in: collection, options: nil).enumerateObjects { asset, _, _ in
                snapshot.selfies.insert(asset.localIdentifier)
            }
        }
        snapshot.albums = found.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        return snapshot
    }

    private func apply(_ snapshot: Snapshot) {
        guard !deleting else { return }
        let old = byID
        allAssets = snapshot.assets
        years = snapshot.years
        albums = snapshot.albums
        selfieIDs = snapshot.selfies
        byID = Dictionary(uniqueKeysWithValues: allAssets.map { ($0.localIdentifier, $0) })
        sizes = sizes.filter { byID[$0.key] != nil && old[$0.key]?.modificationDate == byID[$0.key]?.modificationDate }
        unavailable = []
        results = [:]
        completed.removeAll()
        scanNote = ""
        // Do not discard decisions for inaccessible assets under limited access.
        if authorization == .authorized {
            history.removeAll { byID[$0.id] == nil }
            reviewed = Dictionary(history.map { ($0.id, $0.choice) }, uniquingKeysWith: { _, latest in latest })
            persist()
        }
        loaded = true
        sizePendingItems()
        rebuild(preserveShuffle: true)
        scan()
    }

    private func settingsChanged(previous: MediaFilter? = nil) {
        guard !restoring else { return }
        if let previous, previous != filter {
            let sharedOCR = MediaFilter.textFilters.contains(previous) && MediaFilter.textFilters.contains(filter)
            if !sharedOCR { cancelScan() }
            scanCancelled = false
            scanNote = results[filter].map { "\($0.skipped) unavailable" } ?? ""
            scan()
        }
        rebuild(preserveShuffle: false)
        persist()
    }

    func reshuffle() {
        if order != .shuffle { order = .shuffle }
        else { rebuild(preserveShuffle: false) }
    }

    private func rebuild(preserveShuffle: Bool, preserveSelection: Bool = false) {
        let calendar = Calendar.current
        let cutoff = calendar.date(byAdding: .day, value: -30, to: Date()) ?? Date()
        var albumIDs = Set<String>()
        if filter == .album, let albumID,
           let collection = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [albumID], options: nil).firstObject {
            PHAsset.fetchAssets(in: collection, options: nil).enumerateObjects { asset, _, _ in
                albumIDs.insert(asset.localIdentifier)
            }
        }
        let smartMatches = filter.needsScan ? (results[filter]?.matches ?? []) : nil
        var matching = allAssets.filter { asset in
            if let smartMatches, !smartMatches.contains(asset.localIdentifier) { return false }
            if let year {
                guard let date = asset.creationDate, calendar.component(.year, from: date) == year else { return false }
            }
            if let month {
                guard let date = asset.creationDate, calendar.component(.month, from: date) == month else { return false }
            }
            switch filter {
            case .bursts: return asset.burstIdentifier != nil
            case .similar, .duplicates, .text, .large, .notes, .documents, .receipts, .boards: return true
            case .all: return true
            case .photos: return asset.mediaType == .image
            case .videos: return asset.mediaType == .video
            case .screenshots: return asset.mediaSubtypes.contains(.photoScreenshot)
            case .recordings: return asset.mediaSubtypes.contains(.videoScreenRecording)
            case .selfies: return selfieIDs.contains(asset.localIdentifier)
            case .live: return asset.mediaSubtypes.contains(.photoLive)
            case .favorites: return asset.isFavorite
            case .recent: return (asset.creationDate ?? .distantPast) >= cutoff
            case .album: return albumIDs.contains(asset.localIdentifier)
            }
        }
        switch order {
        case .newest: break // The Photos fetch is already newest first.
        case .oldest: matching.reverse()
        case .shuffle:
            if preserveShuffle && !deck.isEmpty {
                let newByID = Dictionary(uniqueKeysWithValues: matching.map { ($0.localIdentifier, $0) })
                let oldIDs = Set(deck.map(\.localIdentifier))
                matching = deck.compactMap { newByID[$0.localIdentifier] } + matching.filter { !oldIDs.contains($0.localIdentifier) }.shuffled()
            } else { matching.shuffle() }
        }
        let focus = preserveShuffle ? current?.localIdentifier : nil
        deck = matching
        updateCounts()
        let retained = focus.flatMap { id in matching.firstIndex { $0.localIdentifier == id } }
        cursor = retained ?? 0
        if !preserveSelection || retained == nil { advance() }
    }

    private var selfieIDs: Set<String> = []

    func resumeReview() { advance() }

    private func advance() {
        var next = cursor
        while next < deck.count && reviewed[deck[next].localIdentifier] != nil { next += 1 }
        if next == deck.count && reviewedInDeck < deck.count {
            next = deck.firstIndex { reviewed[$0.localIdentifier] == nil } ?? deck.count
        }
        cursor = next
    }

    func decide(_ choice: Choice, assetID: String) {
        guard !deleting, current?.localIdentifier == assetID, reviewed[assetID] == nil else { return }
        history.append(Decision(id: assetID, choice: choice))
        reviewed[assetID] = choice
        reviewedInDeck += 1
        if choice == .delete {
            pendingIDs.append(assetID)
            pending.insert(assetID)
            pendingBytes += sizes[assetID] ?? 0
            if sizes[assetID] == nil { sizePendingItems() }
        }
        advance()
        persist()
    }

    func undo() {
        guard !deleting, let decision = history.last else { return }
        restore(decision.id)
    }

    func undoLastDelete() {
        guard let id = pendingIDs.last else { return }
        restore(id)
    }

    func restore(_ id: String) {
        guard !deleting else { return }
        history.removeAll { $0.id == id }
        reviewed.removeValue(forKey: id)
        updateCounts()
        if let index = deck.firstIndex(where: { $0.localIdentifier == id }) { cursor = index }
        advance()
        persist()
    }

    func resetKeeps() {
        guard !deleting else { return }
        history.removeAll { $0.choice == .keep }
        reviewed = Dictionary(history.map { ($0.id, $0.choice) }, uniquingKeysWith: { _, latest in latest })
        updateCounts()
        cursor = 0; advance(); persist()
    }

    func clearQueue() {
        guard !deleting else { return }
        history.removeAll { $0.choice == .delete }
        reviewed = Dictionary(history.map { ($0.id, $0.choice) }, uniquingKeysWith: { _, latest in latest })
        updateCounts()
        cursor = 0; advance(); persist()
    }

    func deleteQueued() {
        guard !deleting, hasAccess else { return }
        let ids = pendingIDs
        guard !ids.isEmpty else { return }
        // Re-fetch immediately before committing; the library may have changed.
        let result = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
        var assets: [PHAsset] = []
        result.enumerateObjects { asset, _, _ in
            if asset.canPerform(.delete) { assets.append(asset) }
        }
        guard !assets.isEmpty else { notice = "None of the queued items can currently be deleted. Check Photos access or clear the queue."; return }
        let deletingIDs = Set(assets.map(\.localIdentifier))
        let deletionAssets = assets as NSArray
        deleting = true
        PHPhotoLibrary.shared().performChanges({
            PHAssetChangeRequest.deleteAssets(deletionAssets)
        }, completionHandler: { [weak self] success, error in
            Task { @MainActor in
                guard let self else { return }
                self.deleting = false
                if success {
                    self.history.removeAll { deletingIDs.contains($0.id) }
                    self.reviewed = Dictionary(self.history.map { ($0.id, $0.choice) }, uniquingKeysWith: { _, latest in latest })
                    self.sessions[self.sessions.count - 1].record(deletingIDs.map { self.sizes[$0] })
                    self.deck.removeAll { deletingIDs.contains($0.localIdentifier) }
                    self.updateCounts()
                    self.lastDeletionCount = deletingIDs.count
                    self.persist()
                    self.reload()
                    self.notice = "Deleted \(deletingIDs.count) item(s). To recover them, open Recently Deleted in Apple Photos."
                } else {
                    self.notice = "Deletion was not completed. Your queue is unchanged.\n\(error?.localizedDescription ?? "")"
                }
            }
        })
    }

    private func persist() {
        guard !restoring else { return }
        let saved = SavedState(sessions: sessions, history: history, filter: filter, order: order, year: year, month: month, albumID: albumID)
        let url = stateURL
        writer.async { [weak self] in
            do {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try JSONEncoder().encode(saved).write(to: url, options: .atomic)
            } catch {
                Task { @MainActor in self?.notice = "Could not save review progress: \(error.localizedDescription)" }
            }
        }
    }
}
