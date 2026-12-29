# SwipeClean for iPhone

A native SwiftUI app using Apple's PhotoKit framework. It reviews the actual Apple Photos library; it is not a web app or a simulated photo picker. No external packages, account, server, ads, or subscriptions are required by the app itself.

## Install from Xcode

Requirements: a Mac with Xcode 16 or later, an iPhone running iOS 17 or later, and an Apple Account. The project is source code, not a signed IPA.

1. Unzip the project and open `SwipeClean.xcodeproj` on your Mac.
2. In Xcode, open Settings > Accounts and add your Apple Account.
3. Select the SwipeClean project and then the SwipeClean target. Under Signing & Capabilities, enable Automatically manage signing, choose your Personal Team, and change `com.example.swipeclean` to a unique bundle identifier if needed (for example, `com.yourname.swipeclean`).
4. Connect your unlocked iPhone by USB, trust the Mac if prompted, and select the iPhone as the run destination. Enable Developer Mode under Settings > Privacy & Security if iOS requests it; a restart may be necessary.
5. Click Run (the play button). Open SwipeClean and grant Full Access to Photos to review the entire library. Limited Access works for only the items you grant.

A free Apple Account can generally be used for personal development signing, but the app may need to be re-signed/reinstalled after the short provisioning period (typically seven days). TestFlight distribution requires an Apple Developer Program membership and App Store Connect setup. Neither signing nor distribution has been performed here.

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
