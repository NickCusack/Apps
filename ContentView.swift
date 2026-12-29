import SwiftUI
import Photos
import AVKit
import UIKit

struct ContentView: View {
    @ObservedObject var library: LibraryModel
    @State private var showFilters = false
    @State private var showQueue = false
    @State private var confirmReset = false
    @State private var drag: CGSize = .zero
    @State private var showVideo = false

    var body: some View {
        NavigationStack {
            Group {
                if library.hasAccess { reviewScreen }
                else { accessScreen }
            }
            .navigationTitle("SwipeClean")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if library.hasAccess {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { showFilters = true } label: { Image(systemName: "slider.horizontal.3") }
                            .accessibilityLabel("Filters")
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { showQueue = true } label: {
                            Label("\(library.pendingIDs.count)", systemImage: "trash")
                                .foregroundStyle(.red)
                        }.accessibilityLabel("Deletion queue, \(library.pendingIDs.count) items")
                    }
                }
            }
            .sheet(isPresented: $showFilters) { FilterView(library: library, confirmReset: $confirmReset) }
            .sheet(isPresented: $showQueue) { QueueView(library: library) }
            .alert("SwipeClean", isPresented: Binding(get: { library.notice != nil && !showQueue }, set: { if !$0 { library.notice = nil } })) {
                Button("OK") { library.notice = nil }
            } message: { Text(library.notice ?? "") }
        }
    }

    private var accessScreen: some View {
        VStack(spacing: 20) {
            Image(systemName: "photo.on.rectangle.angled").font(.system(size: 64)).foregroundStyle(.tint)
            Text("A cleaner camera roll").font(.largeTitle.bold()).multilineTextAlignment(.center)
            Text("Swipe to keep or remove photos and videos. Your photos stay on your device and nothing is deleted until you confirm.")
                .foregroundStyle(.secondary).multilineTextAlignment(.center)
            if library.authorization == .notDetermined {
                Button("Allow Photos access") { library.requestAccess() }.buttonStyle(.borderedProminent).controlSize(.large)
            } else {
                Button("Open Settings") { if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) } }
                    .buttonStyle(.borderedProminent).controlSize(.large)
                Text("Allow Photos access in Settings to begin.").font(.footnote).foregroundStyle(.secondary)
            }
        }.padding(32)
    }

    private var reviewScreen: some View {
        VStack(spacing: 12) {
            if library.authorization == .limited {
                Button {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                } label: {
                    Label("Limited access · Manage in Settings", systemImage: "info.circle")
                        .font(.caption)
                }
            }
            HStack {
                Button { showFilters = true } label: {
                    HStack(spacing: 6) {
                        Text(library.filter.rawValue).fontWeight(.semibold)
                        if let year = library.year { Text(String(year)) }
                        if let month = library.month { Text(Calendar.current.shortMonthSymbols[month - 1]) }
                        Image(systemName: "chevron.down").font(.caption)
                    }.font(.subheadline)
                }.buttonStyle(.bordered)
                Spacer()
                Button { library.reshuffle() } label: {
                    Image(systemName: "shuffle").foregroundStyle(library.order == .shuffle ? Color.accentColor : Color.secondary)
                }.buttonStyle(.bordered).accessibilityLabel("Shuffle photos")
            }
            HStack {
                Text("\(library.reviewedInDeck) of \(library.total) reviewed")
                Spacer()
                Text("\(max(0, library.total - library.reviewedInDeck)) left")
            }.font(.caption).foregroundStyle(.secondary)
            ProgressView(value: Double(library.reviewedInDeck), total: Double(max(1, library.total)))

            if let asset = library.current {
                photoCard(asset)
                HStack(spacing: 20) {
                    actionButton("Delete", icon: "xmark", color: .red) { library.decide(.delete, assetID: asset.localIdentifier) }
                    actionButton("Undo", icon: "arrow.uturn.backward", color: .orange) { library.undo() }
                        .disabled(library.history.isEmpty || library.deleting)
                    actionButton("Keep", icon: "checkmark", color: .green) { library.decide(.keep, assetID: asset.localIdentifier) }
                }.padding(.vertical, 4)
            } else {
                Spacer()
                Image(systemName: library.total == 0 ? "photo.stack" : "checkmark.circle")
                    .font(.system(size: 58)).foregroundStyle(.secondary)
                Text(library.total == 0 ? "No matching photos" : "You're all caught up").font(.title2.bold())
                Text(library.total == 0 ? "Try changing your filters." : "Change filters or review your deletion queue.")
                    .foregroundStyle(.secondary).multilineTextAlignment(.center)
                Button("Change filters") { showFilters = true }.buttonStyle(.bordered)
                Button("Undo last swipe") { library.undo() }.disabled(library.history.isEmpty || library.deleting)
                Spacer()
            }
            HStack {
                Label("\(library.keptCount) kept", systemImage: "checkmark.circle")
                    .foregroundStyle(.secondary)
                Spacer()
                Button { showQueue = true } label: {
                    Label("Review \(library.pendingIDs.count) deletions", systemImage: "trash")
                        .fontWeight(.semibold)
                }.foregroundStyle(.red)
            }.font(.footnote).padding(.vertical, 8)
        }.padding(.horizontal, 16).padding(.top, 8)
    }

    private func photoCard(_ asset: PHAsset) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 22).fill(Color(uiColor: .secondarySystemBackground))
                AssetImage(asset: asset, target: CGSize(width: min(1800, geo.size.width * 3), height: min(2200, geo.size.height * 3)), mode: .fit)
                    .id(asset.localIdentifier)
                    .frame(width: geo.size.width, height: geo.size.height)
                VStack {
                    HStack {
                        if asset.mediaType == .video {
                            Label(duration(asset.duration), systemImage: "video.fill")
                        } else if asset.mediaSubtypes.contains(.photoLive) {
                            Label("LIVE", systemImage: "livephoto")
                        }
                        Spacer()
                        if asset.isFavorite { Image(systemName: "heart.fill").foregroundStyle(.pink) }
                    }.font(.caption.bold()).padding(12)
                    Spacer()
                    if asset.mediaType == .video {
                        Button { showVideo = true } label: {
                            Image(systemName: "play.circle.fill").font(.system(size: 56)).foregroundStyle(.white)
                                .shadow(radius: 6)
                        }.accessibilityLabel("Play video")
                        Spacer()
                    }
                    HStack {
                        Text(asset.creationDate?.formatted(date: .abbreviated, time: .omitted) ?? "Unknown date")
                        Spacer()
                        Text("\(asset.pixelWidth) × \(asset.pixelHeight)")
                    }.font(.caption.weight(.medium)).padding(12).background(.ultraThinMaterial)
                }
                if abs(drag.width) > 25 {
                    Text(drag.width > 0 ? "KEEP" : "DELETE")
                        .font(.title.bold()).foregroundStyle(drag.width > 0 ? Color.green : Color.red)
                        .padding(10).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(drag.width > 0 ? Color.green : Color.red, lineWidth: 3))
                        .rotationEffect(.degrees(drag.width > 0 ? -12 : 12)).padding(25)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 22))
            .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(.secondary.opacity(0.15)))
            .offset(x: drag.width, y: drag.height * 0.15)
            .rotationEffect(.degrees(Double(drag.width / 24)))
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 18)
                .onChanged { value in if !library.deleting { drag = value.translation } }
                .onEnded { value in
                    let x = value.translation.width
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) { drag = .zero }
                    if abs(x) > max(75, geo.size.width * 0.22) {
                        library.decide(x > 0 ? .keep : .delete, assetID: asset.localIdentifier)
                    }
                })
            .sheet(isPresented: $showVideo) { VideoPreview(asset: asset) }
        }.frame(minHeight: 200)
    }

    private func actionButton(_ title: String, icon: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 24, weight: .semibold))
                    .frame(width: 60, height: 60).background(color.opacity(0.12), in: Circle())
                Text(title).font(.caption.weight(.semibold))
            }.foregroundStyle(color).frame(maxWidth: .infinity)
        }.buttonStyle(.plain).disabled(library.deleting)
    }
}

struct FilterView: View {
    @ObservedObject var library: LibraryModel
    @Binding var confirmReset: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Media") {
                    Picker("Type", selection: $library.filter) {
                        ForEach(MediaFilter.allCases) { Text($0.rawValue).tag($0) }
                    }
                    if library.filter == .album {
                        Picker("Album", selection: $library.albumID) {
                            Text("Select album").tag(nil as String?)
                            ForEach(library.albums) { Text($0.name).tag(Optional($0.id)) }
                        }
                    }
                }
                Section("Date taken") {
                    Picker("Year", selection: $library.year) {
                        Text("All years").tag(nil as Int?)
                        ForEach(library.years, id: \.self) { Text(String($0)).tag(Optional($0)) }
                    }
                    Picker("Month", selection: $library.month) {
                        Text("All months").tag(nil as Int?)
                        ForEach(1...12, id: \.self) { Text(Calendar.current.monthSymbols[$0 - 1]).tag(Optional($0)) }
                    }
                }
                Section("Review order") {
                    Picker("Order", selection: $library.order) {
                        ForEach(ReviewOrder.allCases) { Text($0.rawValue).tag($0) }
                    }
                    Button("Reset filters") { library.filter = .all; library.year = nil; library.month = nil; library.albumID = nil; library.order = .newest }
                }
                Section {
                    Button("Review kept photos again", role: .destructive) { confirmReset = true }
                } footer: { Text("Previously reviewed items are skipped across all filters. Resetting kept items does not change the deletion queue.") }
            }
            .navigationTitle("Filters")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .confirmationDialog("Review all previously kept items again?", isPresented: $confirmReset, titleVisibility: .visible) {
                Button("Reset kept items", role: .destructive) { library.resetKeeps() }
                Button("Cancel", role: .cancel) { }
            }
        }
    }
}

struct QueueView: View {
    @ObservedObject var library: LibraryModel
    @Environment(\.dismiss) private var dismiss
    private enum QueueAction { case delete, clear }
    @State private var confirmAction: QueueAction = .delete
    @State private var showConfirmation = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if library.pendingIDs.isEmpty {
                    ContentUnavailableView("Nothing to delete", systemImage: "trash", description: Text("Photos you swipe left will appear here."))
                } else {
                    List {
                        Section {
                            ForEach(library.pendingAssets, id: \.localIdentifier) { asset in
                                HStack(spacing: 12) {
                                    AssetImage(asset: asset, target: CGSize(width: 160, height: 160), mode: .fill)
                                        .frame(width: 60, height: 60).clipShape(RoundedRectangle(cornerRadius: 8))
                                    VStack(alignment: .leading) {
                                        Text(asset.creationDate?.formatted(date: .abbreviated, time: .omitted) ?? "Unknown date")
                                        Text(asset.mediaType == .video ? "Video · \(duration(asset.duration))" : "Photo").font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Button("Undo") { library.restore(asset.localIdentifier) }.buttonStyle(.bordered)
                                }
                            }
                        } header: { Text("\(library.pendingAssets.count) accessible items") }
                        if library.pendingIDs.count > library.pendingAssets.count {
                            Text("Some queued items are no longer accessible. They will not be deleted unless access is restored.").font(.footnote)
                        }
                        if library.deletableAssets.count < library.pendingAssets.count {
                            Text("Some accessible items cannot be deleted by this app (for example, photos synced from a computer). They will remain queued until you undo their marks.").font(.footnote)
                        }
                        Section {
                            Button("Undo most recent deletion mark") { library.undoLastDelete() }
                            Button("Clear entire queue", role: .destructive) { confirmAction = .clear; showConfirmation = true }
                        }
                    }.disabled(library.deleting)
                    VStack(spacing: 8) {
                        Text("Items move to Recently Deleted in Apple Photos. After confirming, recover them there, not with this app's Undo button.")
                            .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        Button(role: .destructive) { confirmAction = .delete; showConfirmation = true } label: {
                            HStack {
                                if library.deleting { ProgressView().tint(.white) }
                                Text(library.deleting ? "Deleting…" : "Delete \(library.deletableAssets.count) items from iPhone")
                                    .fontWeight(.semibold)
                            }.frame(maxWidth: .infinity).padding(8)
                        }.buttonStyle(.borderedProminent).tint(.red)
                            .disabled(library.deleting || library.deletableAssets.isEmpty)
                    }.padding()
                }
            }
            .navigationTitle("Deletion queue")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.disabled(library.deleting) } }
            .interactiveDismissDisabled(library.deleting)
            .confirmationDialog(confirmAction == .delete ? "Delete these items from Apple Photos?" : "Clear all deletion marks?", isPresented: $showConfirmation, titleVisibility: .visible) {
                if confirmAction == .delete {
                    Button("Delete \(library.deletableAssets.count) items", role: .destructive) { library.deleteQueued() }
                } else {
                    Button("Clear queue", role: .destructive) { library.clearQueue() }
                }
                Button("Cancel", role: .cancel) { }
            } message: {
                Text(confirmAction == .delete ? "If iCloud Photos is enabled, deletions also sync to your other devices. Apple may ask for confirmation." : "Queued photos will return to your review deck. Nothing will be deleted.")
            }
            .alert("SwipeClean", isPresented: Binding(get: { library.notice != nil }, set: { if !$0 { library.notice = nil } })) {
                Button("OK") { library.notice = nil }
            } message: { Text(library.notice ?? "") }
        }
    }
}

private func duration(_ seconds: Double) -> String {
    let s = Int(max(0, seconds))
    return String(format: "%d:%02d", s / 60, s % 60)
}

struct AssetImage: View {
    let asset: PHAsset
    let target: CGSize
    let mode: ContentMode
    @State private var image: UIImage?
    @State private var failed = false
    @State private var request: PHImageRequestID?
    @State private var token = UUID()

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image).resizable().aspectRatio(contentMode: mode)
            } else if failed {
                VStack(spacing: 5) {
                    Image(systemName: "icloud.slash")
                    Text("Preview unavailable").font(.caption2)
                    Button("Retry") { load() }.font(.caption2)
                }.foregroundStyle(.secondary)
            } else { ProgressView() }
        }.frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
            .onAppear { load() }
            .onDisappear { cancel() }
    }

    private func cancel() {
        token = UUID()
        if let request { PHImageManager.default().cancelImageRequest(request) }
        request = nil
    }

    private func load() {
        cancel()
        failed = false
        let currentToken = token
        let options = PHImageRequestOptions()
        options.isNetworkAccessAllowed = true
        options.deliveryMode = .opportunistic
        options.resizeMode = .fast
        request = PHImageManager.default().requestImage(for: asset, targetSize: target,
            contentMode: mode == .fit ? .aspectFit : .aspectFill, options: options) { result, info in
            DispatchQueue.main.async {
                guard token == currentToken else { return }
                if let result { image = result; failed = false }
                else if (info?[PHImageResultIsDegradedKey] as? Bool) != true && (info?[PHImageCancelledKey] as? Bool) != true && image == nil { failed = true }
            }
        }
    }
}

struct VideoPreview: View {
    let asset: PHAsset
    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer?
    @State private var failed = false
    @State private var request: PHImageRequestID?
    @State private var token = UUID()

    var body: some View {
        NavigationStack {
            Group {
                if let player { VideoPlayer(player: player).onAppear { player.play() } }
                else if failed { ContentUnavailableView("Video unavailable", systemImage: "icloud.slash", description: Text("Check your connection and try again.")) }
                else { ProgressView("Loading video…") }
            }.navigationTitle("Video").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }.onAppear {
            let currentToken = token
            let options = PHVideoRequestOptions()
            options.isNetworkAccessAllowed = true
            request = PHImageManager.default().requestPlayerItem(forVideo: asset, options: options) { item, _ in
                DispatchQueue.main.async {
                    guard token == currentToken else { return }
                    if let item { player = AVPlayer(playerItem: item) } else { failed = true }
                }
            }
        }.onDisappear {
            token = UUID()
            player?.pause()
            if let request { PHImageManager.default().cancelImageRequest(request) }
        }
    }
}
