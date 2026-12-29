# SwipeClean 2.0 for iPhone\n\nSwipeClean reviews your Apple Photos library with SwiftUI and PhotoKit on iOS 17 or later. Codemagic generates the Xcode project from the four root Swift files. Pushes to main use the existing PhotoSwpe integration and Com.Cusack.photoswipe signing configuration. App Store Connect manages automatic internal distribution to Personal Testing.

## New in 2.0

- Scroll the strip to preview the centered thumbnail, or tap one to jump there. Browsing leaves decisions unchanged. Resume skips reviewed items. Pinch a photo with two fingers to zoom and drag to pan. Pinch back to fit to resume swiping. Videos autoplay muted with native playback controls.
- Tap the grid to compare nearby photos or scan matches. Choose the best shots and tap Keep. Everything else stays untouched.
- Choose a smart filter to scan automatically. Browse matches as they appear. Cancel keeps partial results. Restart runs the scan again. Similar photos compares Vision feature prints against the previous 40 available images in date order. Exact duplicates requires matching SHA-256 hashes for every Photos resource. Large files starts at 50 MB.
- One OCR scan fills Notes, Documents, Receipts, Whiteboards and All readable text. Vision labels and text patterns are approximate. Review results before making decisions. Scan results stay in memory until the library changes or the app closes. Scans skip unavailable cloud resources. Reading every local resource can take time.
- Tap the chart for pending estimates, confirmed session and lifetime totals, and history. Sessions continue until you start another. Lifetime totals start with version 2.0. Estimates sum available resource bytes and exclude unknown sizes. They do not measure device space recovered.

## Validation

From the repository root run `swiftc -parse *.swift`, `python3 Tests/model.py` and `python3 Tests/workflow.py` with Swift, Python and PyYAML. Set BASE_REF to the branch base for workflow comparison. The model checks use extracted Swift methods, synthetic assets and simulated completion outcomes. The workflow check stubs signing.

On iPhone, update over version 1 with pending decisions. Verify the queue and filters survive. Test video scrubbing without a swipe decision, comparison with unselected items, scan cancellation, limited access, an offline iCloud asset and a large video. Cancel an Apple deletion, then confirm one disposable item. Verify totals after relaunch and restore the item from Recently Deleted.

## Use

- Filter by media type, year, month or album. Date filters use the date taken, not the date imported. The last-30-days filter also uses the creation date.
- Review newest first, oldest first, or shuffled. Tap the shuffle button again for a new random order.
- Swipe right or tap Keep to skip an item; swipe left or tap Delete to queue it. Keep does not alter the original photo, add a favourite, or create a copy.
- Undo reverses the last swipe. In the deletion queue, undo any individual mark, undo the latest deletion mark, or clear the entire queue.
- Review the queue and confirm deletion. PhotoKit requests deletion from the actual Photos library. iOS controls its own permission/confirmation UI. A canceled or failed deletion leaves the queue intact. Items that cannot be deleted by PhotoKit are excluded.
- Confirmed deletions cannot be undone inside SwipeClean. Recover them in Apple Photos > Recently Deleted, generally within 30 days. With iCloud Photos enabled, deletion also syncs to other devices. Storage may not be freed immediately.
- Review decisions and filter settings are saved locally. The app skips previously reviewed items across filters. The filter screen can reset kept items. Shuffle order is not persisted across app relaunches, but reviewed items are still skipped.
- Video playback and image previews can request originals/previews from iCloud when necessary. No data is sent to an app-owned server. The app does not permanently empty Recently Deleted.

## Verification status and suggested first-run tests

Swift source syntax and the Xcode project property-list format were checked in a Linux environment. Apple's iOS SDK, Xcode build, signing, simulator and physical-device testing were not available. The project has not been compiled against PhotoKit or SwiftUI and may need SDK-specific fixes. Use disposable screenshots for initial tests; avoid testing with irreplaceable photos.

1. Grant full access and check year, screenshot, video, selfie and shuffle filters.
2. Swipe right, swipe left, undo each, and verify that the original photos remain in Apple Photos.
3. Mark two disposable screenshots, relaunch the app, and verify that the queue persists.
4. Cancel the deletion confirmation and verify that both screenshots remain queued and in Photos.
5. Confirm deletion of one disposable screenshot and verify that it appears in Recently Deleted; recover it manually.
6. Repeat with limited access, a video, and an iCloud-only image if applicable.

## Known scope limits

- No direct in-app restore after a confirmed PhotoKit deletion: Apple does not expose a public Recently Deleted restore API to third-party apps.
- No byte-level storage savings estimate: public PhotoKit metadata does not reliably expose actual reclaimable on-device storage, particularly with iCloud optimized storage. The app displays item counts instead.
- Live Photos are shown as still previews. Videos have playback. No duplicate detection or automatic deletion is included.
