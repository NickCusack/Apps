import Foundation
import Photos
import Vision
import CryptoKit
import UIKit

struct Session: Identifiable, Codable {
    var id = UUID()
    var started = Date()
    var count = 0
    var bytes: Int64 = 0
    var unknown = 0

    mutating func record(_ sizes: [Int64?]) {
        for size in sizes {
            count += 1
            if let size { bytes += size } else { unknown += 1 }
        }
    }

    var summary: String {
        let gb = String(format: "%.3f GB", Double(bytes) / 1e9)
        return "\(count) deleted · ≈ \(gb)" + (unknown > 0 ? " · \(unknown) unsized" : "")
    }
}

func mediaSize(_ bytes: Int64) -> String {
    if bytes == 0 { return "0 MB" }
    if bytes >= 1_000_000_000 { return String(format: "%.2f GB", Double(bytes) / 1e9) }
    if bytes < 10_000 { return "<0.01 MB" }
    return String(format: "%.2f MB", Double(bytes) / 1e6)
}

// Stream resources without retaining a whole movie or downloading iCloud originals.
private final class ResourceRead: @unchecked Sendable {
    private let lock = NSLock()
    private var request: PHAssetResourceDataRequestID?
    private var cancelled = false
    private var bytes: Int64 = 0
    private var hash = SHA256()

    func cancel() {
        lock.lock()
        cancelled = true
        let id = request
        lock.unlock()
        if let id { PHAssetResourceManager.default().cancelDataRequest(id) }
    }

    func read(_ resource: PHAssetResource, digest: Bool) async -> (Int64, Data)? {
        await withTaskCancellationHandler(operation: {
            await withCheckedContinuation { continuation in
                let options = PHAssetResourceRequestOptions()
                options.isNetworkAccessAllowed = false
                let id = PHAssetResourceManager.default().requestData(for: resource, options: options) { data in
                    self.lock.lock()
                    self.bytes += Int64(data.count)
                    if digest { self.hash.update(data: data) }
                    self.lock.unlock()
                } completionHandler: { error in
                    self.lock.lock()
                    defer { self.lock.unlock() }
                    guard error == nil, !self.cancelled, self.bytes > 0 else {
                        continuation.resume(returning: nil)
                        return
                    }
                    continuation.resume(returning: (self.bytes, digest ? Data(self.hash.finalize()) : Data()))
                }
                lock.lock()
                request = id
                let stop = cancelled
                lock.unlock()
                if stop { PHAssetResourceManager.default().cancelDataRequest(id) }
            }
        }, onCancel: { self.cancel() })
    }
}

func measure(_ asset: PHAsset, verify: Bool = false) async -> (bytes: Int64, key: Data?)? {
    let resources = PHAssetResource.assetResources(for: asset)
    guard !resources.isEmpty else { return nil }
    var bytes: Int64 = 0
    var key = Data()
    for resource in resources.sorted(by: { $0.type.rawValue < $1.type.rawValue }) {
        guard !Task.isCancelled, let (count, hash) = await ResourceRead().read(resource, digest: verify) else { return nil }
        bytes += count
        if verify {
            key.append(Data("\(resource.type.rawValue):\(count):".utf8))
            key.append(hash)
        }
    }
    return (bytes, verify ? key : nil)
}

struct ScanResult {
    var matches = Set<String>()
    var textMatches = [MediaFilter: Set<String>]()
    var peers = [String: [String]]()
    var sizes = [String: Int64]()
    var skipped = 0

    mutating func pair(_ id: String, _ other: String) {
        matches.insert(id)
        matches.insert(other)
        peers[id, default: []].append(other)
        peers[other, default: []].append(id)
    }
}

enum LocalScan {
    // The worker runs outside the main actor. Keep a bounded chronological
    // window of Vision prints instead of comparing every pair in the library.
    static func run(_ assets: [PHAsset], filter: MediaFilter,
                    progress: @escaping @MainActor (Int, ScanResult) -> Void) async -> ScanResult {
        var result = ScanResult()
        var fingerprints = [Data: String]()
        var recent = [(String, VNFeaturePrintObservation)]()
        var lastUpdate = Date.distantPast
        for (index, asset) in assets.enumerated() {
            if Task.isCancelled { break }
            let id = asset.localIdentifier
            if filter == .large || filter == .duplicates {
                if let measurement = await measure(asset, verify: filter == .duplicates) {
                    result.sizes[id] = measurement.bytes
                    if let key = measurement.key {
                        if let first = fingerprints[key] { result.pair(id, first) }
                        else { fingerprints[key] = id }
                    } else if measurement.bytes >= 50_000_000 { result.matches.insert(id) }
                } else { result.skipped += 1 }
            } else if asset.mediaType == .image {
                autoreleasepool {
                    guard let image = preview(asset, side: filter == .similar ? 384 : 1280) else {
                        result.skipped += 1
                        return
                    }
                    let handler = VNImageRequestHandler(cgImage: image, options: [:])
                    do {
                        if filter == .similar {
                            let request = VNGenerateImageFeaturePrintRequest()
                            request.revision = VNGenerateImageFeaturePrintRequestRevision2
                            try handler.perform([request])
                            guard let printValue = request.results?.first as? VNFeaturePrintObservation else {
                                result.skipped += 1
                                return
                            }
                            var best: Float = 0.52
                            var closest: String?
                            for (other, candidate) in recent {
                                var distance: Float = 0
                                try printValue.computeDistance(&distance, to: candidate)
                                if distance < best { closest = other; best = distance }
                            }
                            if let closest { result.pair(id, closest) }
                            recent.append((id, printValue))
                            if recent.count > 40 { recent.removeFirst() }
                        } else {
                            let request = VNRecognizeTextRequest()
                            request.recognitionLevel = .accurate
                            request.usesLanguageCorrection = false
                            try handler.perform([request])
                            let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first }
                                .filter { $0.confidence >= 0.4 && $0.string.count >= 2 }
                                .map { $0.string }
                            guard !lines.isEmpty else { return }
                            // Keep only category membership, never the recognized content.
                            let classifier = VNClassifyImageRequest()
                            try? handler.perform([classifier])
                            let labels = (classifier.results ?? []).filter { $0.confidence > 0.15 }.map { $0.identifier }
                            for category in textCategories(lines, labels: labels) {
                                result.textMatches[category, default: []].insert(id)
                            }
                        }
                    } catch { result.skipped += 1 }
                }
            }
            if Date().timeIntervalSince(lastUpdate) > 0.75 {
                await progress(index + 1, result)
                lastUpdate = Date()
            }
        }
        return result
    }

    private static func preview(_ asset: PHAsset, side: CGFloat) -> CGImage? {
        let options = PHImageRequestOptions()
        options.isSynchronous = true
        options.isNetworkAccessAllowed = false
        options.resizeMode = .fast
        var image: CGImage?
        PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: side, height: side),
                                               contentMode: .aspectFit, options: options) { value, _ in
            image = value?.cgImage
        }
        return image
    }
}

// Suggestions may overlap. Keep an inclusive OCR category for ambiguous images.
func textCategories(_ lines: [String], labels: [String]) -> Set<MediaFilter> {
    var categories: Set<MediaFilter> = [.text]
    let content = lines.joined(separator: " ").lowercased()
    let tags = labels.joined(separator: " ").lowercased()
    let prices = lines.filter { $0.range(of: #"\d+[.,]\d{2}\b"#, options: .regularExpression) != nil }
    if tags.contains("receipt") || prices.count >= 3 ||
        (!prices.isEmpty && ["total", "tax", "payment", "subtotal"].contains(where: content.contains)) {
        categories.insert(.receipts)
    }
    if tags.contains("whiteboard") || tags.contains("white_board") || tags.contains("dry_erase") {
        categories.insert(.boards)
    }
    if tags.contains("document") || tags.contains("paper") || lines.count >= 6 {
        categories.insert(.documents)
    }
    if tags.contains("handwriting") || tags.contains("notebook") || lines.count < 6 {
        categories.insert(.notes)
    }
    return categories
}
