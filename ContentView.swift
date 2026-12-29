import SwiftUI
import Photos
import AVKit
import UIKit

struct ContentView: View {
    @ObservedObject var library: LibraryModel
    @State private var showFilters = false
    @State private var showQueue = false
    @State private var confirmReset = false
    @State private var inspectingPhoto = false
    @State private var drag: CGSize = .zero
    @State private var showStats = false
    @State private var showCompare = false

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
                        Button { showStats = true } label: { Image(systemName: "chart.bar.fill") }
                            .accessibilityLabel("Storage and sessions")
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { showQueue = true } label: {
                            Label("\(library.pendingIDs.count)", systemImage: "trash")
                                .foregroundStyle(.red)
                        }.accessibilityLabel("Deletion queue, \(library.pendingIDs.count) items")
                    }
                }
            }
            .sheet(isPresented: $showStats) { StatsView(library: library) }
            .sheet(isPresented: $showCompare) { ComparisonView(library: library) }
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
        VStack(spacing: 7) {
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
                Button { showCompare = true } label: { Image(systemName: "square.grid.2x2") }
                    .accessibilityLabel("Compare photos").disabled(library.current == nil)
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

            if library.filter.needsScan {
                HStack {
                    if let progress = library.scanProgress {
                        Text("Scanning…")
                        ProgressView(value: progress)
                        Text(progress, format: .percent.precision(.fractionLength(0)))
                        Button("Cancel") { library.cancelScan() }
                    } else if library.loading {
                        ProgressView("Loading library…")
                    } else if library.scanCancelled {
                        Text("Scan stopped · Partial results")
                        Spacer()
                        Button("Restart") { library.scan() }
                    } else {
                        Text("Scan complete · \(library.total) matches · \(library.scanNote)")
                    }
                }.font(.caption)
            }
            if let asset = library.current {
                photoCard(asset)
                    .id(asset.localIdentifier)
                    .onChange(of: asset.localIdentifier, initial: true) { _, _ in
                        inspectingPhoto = false
                        drag = .zero
                    }
                Filmstrip(library: library)
                if let choice = library.reviewed[asset.localIdentifier] {
                    HStack {
                        Text(choice == .keep ? "Kept" : "Queued for deletion")
                        Button("Undo decision") { library.restore(asset.localIdentifier) }
                        Button("Resume") { library.resumeReview() }
                    }.font(.footnote).frame(height: 64)
                } else {
                    HStack(spacing: 20) {
                        actionButton("Delete", icon: "xmark", color: .red) { library.decide(.delete, assetID: asset.localIdentifier) }
                        actionButton("Undo", icon: "arrow.uturn.backward", color: .orange) { library.undo() }
                            .disabled(library.history.isEmpty || library.deleting)
                        actionButton("Keep", icon: "checkmark", color: .green) { library.decide(.keep, assetID: asset.localIdentifier) }
                    }
                }
            } else if library.filter.needsScan && (library.scanProgress != nil || library.loading || library.scanCancelled) {
                Spacer()
                if library.scanCancelled {
                    Text("Scan stopped").font(.headline)
                } else {
                    ProgressView()
                    Text(library.total == 0 ? "Looking for matches…" : "Looking for more matches…")
                        .font(.headline)
                    Text("Photos will appear as they’re found.").foregroundStyle(.secondary)
                }
                if !library.deck.isEmpty { Filmstrip(library: library) }
                Spacer()
            } else {
                Spacer()
                Image(systemName: library.total == 0 ? "photo.stack" : "checkmark.circle")
                    .font(.system(size: 58)).foregroundStyle(.secondary)
                Text(library.total == 0 ? "No matching photos" : "You're all caught up").font(.title2.bold())
                Text(library.total == 0 ? "Try changing your filters." : "Change filters or review your deletion queue.")
                    .foregroundStyle(.secondary).multilineTextAlignment(.center)
                if !library.deck.isEmpty { Filmstrip(library: library) }
                Button("Change filters") { showFilters = true }.buttonStyle(.bordered)
                Button("Undo last swipe") { library.undo() }.disabled(library.history.isEmpty || library.deleting)
                Spacer()
            }
            HStack {
                Label("\(library.keptCount) kept", systemImage: "checkmark.circle")
                    .foregroundStyle(.secondary)
                Spacer()
                Button { showQueue = true } label: {
                    Label("Review \(library.pendingIDs.count) · ≈ \(mediaSize(library.pendingBytes))", systemImage: "trash")
                        .fontWeight(.semibold)
                }.foregroundStyle(.red)
            }.font(.footnote).padding(.vertical, 8)
        }.padding(.horizontal, 16).padding(.top, 8)
    }

    private func photoCard(_ asset: PHAsset) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 22).fill(Color(uiColor: .secondarySystemBackground))
                VStack(spacing: 0) {
                    if asset.mediaType == .video {
                        VideoPreview(asset: asset)
                    } else {
                        AssetImage(asset: asset, target: CGSize(width: min(1800, geo.size.width * 3),
                                   height: min(2200, geo.size.height * 3)), mode: .fit,
                                   onZoom: { active in
                            guard library.current?.localIdentifier == asset.localIdentifier else { return }
                            inspectingPhoto = active
                            if active { drag = .zero }
                        })
                    }
                    HStack {
                        if asset.isFavorite { Image(systemName: "heart.fill").foregroundStyle(.pink) }
                        if asset.mediaSubtypes.contains(.photoLive) { Image(systemName: "livephoto") }
                        Text(asset.creationDate?.formatted(date: .abbreviated, time: .omitted) ?? "Unknown date")
                        Spacer()
                        SizeLabel(asset: asset, library: library)
                    }.font(.caption.weight(.medium)).padding(10).background(.ultraThinMaterial)
                }.frame(width: geo.size.width, height: geo.size.height)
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
            .simultaneousGesture(DragGesture(minimumDistance: 18)
                .onChanged { value in if canSwipe(value.startLocation, asset, geo.size.height) { drag = value.translation } }
                .onEnded { value in
                    let x = value.translation.width
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) { drag = .zero }
                    if canSwipe(value.startLocation, asset, geo.size.height), abs(x) > max(75, geo.size.width * 0.22) {
                        library.decide(x > 0 ? .keep : .delete, assetID: asset.localIdentifier)
                    }
                }, including: inspectingPhoto ? .subviews : .all)

        }.frame(minHeight: 110)
    }

    private func canSwipe(_ point: CGPoint, _ asset: PHAsset, _ height: CGFloat) -> Bool {
        guard !inspectingPhoto, !library.deleting, library.reviewed[asset.localIdentifier] == nil else { return false }
        // Leave the native video scrubber and volume controls to AVKit.
        return asset.mediaType != .video || (point.y > 54 && point.y < height - 110)
    }

    private func actionButton(_ title: String, icon: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 24, weight: .semibold))
                    .frame(width: 48, height: 48).background(color.opacity(0.12), in: Circle())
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
                if library.filter.needsScan {
                    Section("On-device scan") {
                        Text("Matches appear automatically as scanning progresses. Scans use locally available media across your library. Date filters narrow the results. Unavailable iCloud content may be skipped.")
                        switch library.filter {
                        case .similar: Text("Vision compares nearby shots in date order. Check suggested matches before deciding.")
                        case .text, .notes, .documents, .receipts, .boards: Text("One scan fills all text filters. Vision labels and text patterns suggest categories. Try All readable text for missed items.")
                        case .large: Text("Includes files of 50 MB or more.")
                        default: Text("Exact matches require identical resource bytes. Scanning large videos can take time.")
                        }
                    }.font(.footnote)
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
                                    SizeLabel(asset: asset, library: library).font(.caption)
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
                        Estimate(library: library)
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
    var onZoom: ((Bool) -> Void)? = nil
    @State private var image: UIImage?
    @State private var failed = false
    @State private var request: PHImageRequestID?
    @State private var token = UUID()

    var body: some View {
        ZStack {
            if let image {
                if let onZoom {
                    ZoomPhoto(image: image, onZoom: onZoom)
                } else {
                    Image(uiImage: image).resizable().aspectRatio(contentMode: mode)
                }
            } else if failed {
                VStack(spacing: 5) {
                    Image(systemName: "icloud.slash")
                    Text("Preview unavailable").font(.caption2)
                    Button("Retry") { load() }.font(.caption2)
                }.foregroundStyle(.secondary)
            } else { ProgressView() }
        }.frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
            .onAppear { load() }
            .onDisappear { cancel(); image = nil }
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
    @State private var muted = true
    @State private var player: AVPlayer?
    @State private var failed = false
    @State private var request: PHImageRequestID?
    @State private var token = UUID()

    var body: some View {
        ZStack(alignment: .topTrailing) {
            if let player {
                VideoPlayer(player: player)
                Button {
                    muted.toggle()
                    player.isMuted = muted
                } label: {
                    Image(systemName: muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .frame(width: 44, height: 44).background(.regularMaterial, in: Circle())
                }.padding(8).accessibilityLabel(muted ? "Unmute" : "Mute")
            } else if failed {
                ContentUnavailableView("Video unavailable", systemImage: "icloud.slash")
            } else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
        }.onAppear {
            let currentToken = token
            let options = PHVideoRequestOptions()
            options.isNetworkAccessAllowed = true
            request = PHImageManager.default().requestPlayerItem(forVideo: asset, options: options) { item, _ in
                DispatchQueue.main.async {
                    guard token == currentToken else { return }
                    if let item {
                        let inline = AVPlayer(playerItem: item)
                        inline.isMuted = muted
                        player = inline
                        inline.play()
                    } else { failed = true }
                }
            }
        }.onDisappear {
            token = UUID()
            player?.pause()
            if let request { PHImageManager.default().cancelImageRequest(request) }
        }
    }
}

private struct SizeLabel: View {
    let asset: PHAsset
    @ObservedObject var library: LibraryModel

    var body: some View {
        let id = asset.localIdentifier
        Text(library.sizes[id].map(mediaSize) ?? (library.unavailable.contains(id) ? "Size unavailable" : "Sizing…"))
            .monospacedDigit()
            .task(id: ObjectIdentifier(asset)) { await library.readSize(asset) }
    }
}

private struct Filmstrip: View {
    @ObservedObject var library: LibraryModel

    @State private var centered: Int?
    private let thumbnailWidth: CGFloat = 39

    var body: some View {
        GeometryReader { geometry in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 4) {
                    ForEach(library.deck.indices, id: \.self) { index in
                        let item = library.deck[index]
                        let selected = index == library.cursor
                        Button { library.browse(index) } label: {
                            AssetImage(asset: item, target: CGSize(width: 120, height: 150), mode: .fill)
                                .id(item.localIdentifier)
                                .frame(width: thumbnailWidth, height: 50)
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                                .overlay {
                                    if selected {
                                        RoundedRectangle(cornerRadius: 6).strokeBorder(Color.accentColor, lineWidth: 3)
                                    }
                                }
                                .overlay(alignment: .bottomTrailing) {
                                    if let choice = library.reviewed[item.localIdentifier] {
                                        Image(systemName: choice == .keep ? "checkmark.circle.fill" : "trash.circle.fill")
                                            .foregroundStyle(.white, choice == .keep ? Color.green : Color.red)
                                    }
                                }
                        }.buttonStyle(.plain)
                        .accessibilityLabel("Browse item \(index + 1)")
                    }
                }
                .scrollTargetLayout()
            }
            // A one-thumbnail alignment area lets even the first and last items center.
            .contentMargins(.horizontal, max(0, (geometry.size.width - thumbnailWidth) / 2), for: .scrollContent)
            .scrollIndicators(.hidden)
            .scrollTargetBehavior(.viewAligned(limitBehavior: .never))
            .scrollPosition(id: $centered, anchor: .center)
            .onChange(of: centered) { _, index in
                // Never turn the end-of-review sentinel into a new selection on layout.
                guard library.current != nil, let index, index != library.cursor else { return }
                library.browse(index)
            }
            .onChange(of: library.cursor, initial: true) { _, index in
                // Tap, swipe or undo can move the cursor independently of scrolling.
                // Avoid writing back during a drag, which would interrupt momentum.
                guard !library.deck.isEmpty else { return }
                let target = min(index, library.deck.count - 1)
                if centered != target { centered = target }
            }
        }.frame(height: 52)
    }
}

private struct ComparisonView: View {
    @ObservedObject var library: LibraryModel
    @Environment(\.dismiss) private var dismiss
    @State private var picks = Set<String>()

    var body: some View {
        NavigationStack {
            ScrollView {
                Text("Select the best shots to keep. Unselected items stay unchanged.")
                    .font(.subheadline).foregroundStyle(.secondary)
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                    ForEach(library.comparison, id: \.localIdentifier) { asset in
                        let id = asset.localIdentifier
                        Button {
                            if !picks.insert(id).inserted { picks.remove(id) }
                        } label: {
                            VStack {
                                AssetImage(asset: asset, target: CGSize(width: 750, height: 900), mode: .fit)
                                    .frame(height: 210)
                                    .background(Color(uiColor: .secondarySystemBackground))
                                    .clipShape(RoundedRectangle(cornerRadius: 12))
                                HStack {
                                    if let choice = library.reviewed[id] {
                                        Text(choice == .keep ? "Kept" : "Queued")
                                    } else {
                                        Image(systemName: picks.contains(id) ? "checkmark.circle.fill" : "circle")
                                    }
                                    SizeLabel(asset: asset, library: library)
                                }.font(.caption)
                            }
                        }.disabled(library.reviewed[id] != nil)
                    }
                }
            }.padding(.horizontal)
            .navigationTitle("Compare").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Keep \(picks.count)") { library.keepSelected(picks); dismiss() }
                        .disabled(picks.isEmpty || library.deleting)
                }
            }
        }
    }
}

private struct Estimate: View {
    @ObservedObject var library: LibraryModel
    var body: some View {
        let missing = library.pendingIDs.filter { library.sizes[$0] == nil }.count
        Text("\(library.pendingIDs.count) pending · ≈ \(mediaSize(library.pendingBytes))" +
             (missing > 0 ? " · \(missing) unsized" : ""))
            .font(.subheadline.weight(.medium))
    }
}

private struct StatsView: View {
    @ObservedObject var library: LibraryModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("Estimated savings") { Estimate(library: library) }
                Section("Current session") {
                    if let current = library.sessions.last {
                        Text(current.started.formatted()).font(.caption).foregroundStyle(.secondary)
                        Text(current.summary)
                    }
                    Button("Start new session") { library.newSession() }.disabled(library.deleting)
                    Text("Your queue and review progress carry over.").font(.caption).foregroundStyle(.secondary)
                }
                Section {
                    Text(library.lifetime.summary)
                } header: { Text("Lifetime since 2.0") } footer: {
                    Text("Only confirmed deletions count. Estimates sum available media resources. Actual space recovered depends on iCloud optimization and Recently Deleted. Unknown sizes are excluded.")
                }
                Section("Session history") {
                    ForEach(Array(library.sessions.dropLast().reversed())) { session in
                        VStack(alignment: .leading) {
                            Text(session.started.formatted()).font(.caption).foregroundStyle(.secondary)
                            Text(session.summary)
                        }
                    }
                }
            }
            .navigationTitle("Storage").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
    }
}

/// Keep the native pinch focal point and pan bounds inside the review card.
private struct ZoomPhoto: UIViewRepresentable {
    let image: UIImage
    let onZoom: (Bool) -> Void

    func makeUIView(context: Context) -> PhotoScrollView {
        PhotoScrollView(frame: .zero)
    }

    func updateUIView(_ view: PhotoScrollView, context: Context) {
        view.onZoom = onZoom
        if view.photo.image !== image {
            view.photo.image = image
            view.setNeedsLayout()
        }
    }

    final class PhotoScrollView: UIScrollView, UIScrollViewDelegate {
        let photo = UIImageView()
        var onZoom: ((Bool) -> Void)?
        private var viewport = CGSize.zero

        override init(frame: CGRect) {
            super.init(frame: frame)
            delegate = self
            maximumZoomScale = 5
            showsHorizontalScrollIndicator = false
            showsVerticalScrollIndicator = false
            contentInsetAdjustmentBehavior = .never
            photo.contentMode = .scaleAspectFit
            addSubview(photo)
            // Leave one-finger review swipes to SwiftUI until magnified.
            panGestureRecognizer.minimumNumberOfTouches = 2
        }

        required init?(coder: NSCoder) { fatalError("Programmatic view only") }

        override func layoutSubviews() {
            super.layoutSubviews()
            guard let size = photo.image?.size, size.width > 0, size.height > 0,
                  bounds.width > 0, bounds.height > 0 else { return }
            if viewport != bounds.size {
                viewport = bounds.size
                setZoomScale(1, animated: false)
            }
            if zoomScale == 1 && !isZooming {
                let fit = min(bounds.width / size.width, bounds.height / size.height)
                let fitted = CGSize(width: size.width * fit, height: size.height * fit)
                if photo.bounds.size != fitted {
                    photo.frame = CGRect(origin: .zero, size: fitted)
                    contentSize = fitted
                }
            }
            centerPhoto()
        }

        private func centerPhoto() {
            photo.center = CGPoint(x: max(bounds.width, photo.frame.width) / 2,
                                   y: max(bounds.height, photo.frame.height) / 2)
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { photo }

        func scrollViewWillBeginZooming(_ scrollView: UIScrollView, with view: UIView?) {
            onZoom?(true)
        }

        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            centerPhoto()
        }

        func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
            panGestureRecognizer.minimumNumberOfTouches = scale > 1 ? 1 : 2
            onZoom?(scale > 1)
        }
    }
}
