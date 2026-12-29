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
    @Published var filter: MediaFilter = .all { didSet { settingsChanged() } }
    @Published var order: ReviewOrder = .newest { didSet { settingsChanged() } }
    @Published var year: Int? = nil { didSet { settingsChanged() } }
    @Published var month: Int? = nil { didSet { settingsChanged() } }
    @Published var albumID: String? = nil { didSet { settingsChanged() } }

    private var allAssets: [PHAsset] = []
    private var byID: [String: PHAsset] = [:]
    private var restoring = true
    private var loaded = false
    private let stateURL: URL

    override init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        stateURL = base.appendingPathComponent("SwipeClean", isDirectory: true).appendingPathComponent("review.json")
        super.init()
        if let data = try? Data(contentsOf: stateURL), let saved = try? JSONDecoder().decode(SavedState.self, from: data) {
            history = saved.history
            reviewed = Dictionary(saved.history.map { ($0.id, $0.choice) }, uniquingKeysWith: { _, latest in latest })
            filter = saved.filter; order = saved.order; year = saved.year; month = saved.month; albumID = saved.albumID
        }
        restoring = false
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
    var pendingIDs: [String] { history.filter { $0.choice == .delete }.map(\.id) }
    var pendingAssets: [PHAsset] { pendingIDs.compactMap { byID[$0] } }
    var deletableAssets: [PHAsset] { pendingAssets.filter { $0.canPerform(.delete) } }
    var keptCount: Int { reviewed.values.filter { $0 == .keep }.count }
    var reviewedInDeck: Int { deck.reduce(0) { $0 + (reviewed[$1.localIdentifier] == nil ? 0 : 1) } }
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
            allAssets = []; byID = [:]; deck = []; cursor = 0; loaded = false
            return
        }
        if changed || force || !loaded { reload() }
    }

    private func reload() {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        let result = PHAsset.fetchAssets(with: options)
        var assets: [PHAsset] = []
        result.enumerateObjects { asset, _, _ in
            if asset.mediaType == .image || asset.mediaType == .video { assets.append(asset) }
        }
        allAssets = assets
        byID = Dictionary(uniqueKeysWithValues: assets.map { ($0.localIdentifier, $0) })
        let calendar = Calendar.current
        years = Array(Set(assets.compactMap { $0.creationDate.map { calendar.component(.year, from: $0) } })).sorted(by: >)
        let collections = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: nil)
        var found: [AlbumInfo] = []
        collections.enumerateObjects { collection, _, _ in
            found.append(AlbumInfo(id: collection.localIdentifier, name: collection.localizedTitle ?? "Untitled album"))
        }
        selfieIDs = []
        let selfieCollections = PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: .smartAlbumSelfPortraits, options: nil)
        selfieCollections.enumerateObjects { collection, _, _ in
            PHAsset.fetchAssets(in: collection, options: nil).enumerateObjects { asset, _, _ in
                self.selfieIDs.insert(asset.localIdentifier)
            }
        }
        albums = found.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        // Do not discard decisions for inaccessible assets under limited access.
        if authorization == .authorized {
            history.removeAll { byID[$0.id] == nil }
            reviewed = Dictionary(history.map { ($0.id, $0.choice) }, uniquingKeysWith: { _, latest in latest })
            persist()
        }
        loaded = true
        rebuild(preserveShuffle: true)
    }

    private func settingsChanged() {
        guard !restoring else { return }
        rebuild(preserveShuffle: false)
        persist()
    }

    func reshuffle() {
        if order != .shuffle { order = .shuffle }
        else { rebuild(preserveShuffle: false) }
    }

    private func rebuild(preserveShuffle: Bool) {
        let calendar = Calendar.current
        let cutoff = calendar.date(byAdding: .day, value: -30, to: Date()) ?? Date()
        var albumIDs = Set<String>()
        if filter == .album, let albumID,
           let collection = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [albumID], options: nil).firstObject {
            PHAsset.fetchAssets(in: collection, options: nil).enumerateObjects { asset, _, _ in
                albumIDs.insert(asset.localIdentifier)
            }
        }
        var matching = allAssets.filter { asset in
            if let year {
                guard let date = asset.creationDate, calendar.component(.year, from: date) == year else { return false }
            }
            if let month {
                guard let date = asset.creationDate, calendar.component(.month, from: date) == month else { return false }
            }
            switch filter {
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
        deck = matching
        cursor = 0
        advance()
    }

    private var selfieIDs: Set<String> = []

    private func advance() {
        while cursor < deck.count && reviewed[deck[cursor].localIdentifier] != nil { cursor += 1 }
    }

    func decide(_ choice: Choice, assetID: String) {
        guard !deleting, current?.localIdentifier == assetID, reviewed[assetID] == nil else { return }
        history.append(Decision(id: assetID, choice: choice))
        reviewed[assetID] = choice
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
        if let index = deck.firstIndex(where: { $0.localIdentifier == id }) { cursor = min(cursor, index) }
        advance()
        persist()
    }

    func resetKeeps() {
        guard !deleting else { return }
        history.removeAll { $0.choice == .keep }
        reviewed = Dictionary(history.map { ($0.id, $0.choice) }, uniquingKeysWith: { _, latest in latest })
        cursor = 0; advance(); persist()
    }

    func clearQueue() {
        guard !deleting else { return }
        history.removeAll { $0.choice == .delete }
        reviewed = Dictionary(history.map { ($0.id, $0.choice) }, uniquingKeysWith: { _, latest in latest })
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
        let saved = SavedState(history: history, filter: filter, order: order, year: year, month: month, albumID: albumID)
        do {
            try FileManager.default.createDirectory(at: stateURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(saved).write(to: stateURL, options: .atomic)
        } catch { notice = "Could not save review progress: \(error.localizedDescription)" }
    }
}
