<!--

This source file is part of the My Heart Counts iOS open-source project

SPDX-FileCopyrightText: 2026 Stanford University

SPDX-License-Identifier: MIT

-->

# Screenshots

`fastlane screenshots` captures the images for the App Store (`fastlane/screenshots`) and the README (`assets/screenshots`).
It creates its own simulators, runs two of them at a time, and deletes them again afterwards, so existing simulators aren't touched.
CI doesn't run it.

## Capturing

1. Install Xcode 27.3 or later, with the matching iOS Simulator runtime. Earlier versions can't open and close the iPhone Duo.
2. Start the Firebase emulators, as described in the [project README](../README.md#the-firebase-environment).
3. Run the lane from the root of the repository:
   ```sh
   fastlane screenshots
   ```
4. Look at every image before committing it.

Pass `device:` to only capture some of the images, e.g. `fastlane screenshots device:duo`.

| `device:` | Images | Languages |
| --- | --- | --- |
| `pro_max` | App Store, iPhone 18 Pro Max; also the README's light images | en-US, es-ES, en-GB |
| `duo` | App Store, outer and inner display of the iPhone Duo | en-US, es-ES, en-GB |
| `readme_dark` | The README's dark images | en-US, es-ES |

`only:` limits it further, to languages, scenes or both, e.g. `only:es-ES`, `only:stats`, or `only:en-US/home,en-US/stats`.
If something fails, the images captured until then are saved nonetheless, and the lane lists the missing ones, to be passed as `only:`.

The Apple Watch images (`*_APP_WATCH_ULTRA_*.jpg`) aren't captured by the lane, and stay as they are.

A production release uploads everything in `fastlane/screenshots`, and replaces the images that are in App Store Connect.

## How it works

- [`MHCScreenshotting`](../MyHeartCountsUITests/Screenshotting/MHCScreenshotting.swift) enrolls a new account for every language, adds demo data, and brings one scene after the other on screen. The Stats tab shows [`DemoParticipationStats`](../MyHeartCounts/Utils/Demo/DemoParticipationStats.swift).
- [`capture_screenshots.rb`](capture_screenshots.rb) runs that test and takes the pictures with `simctl`, since XCTest can return the wrong one of the iPhone Duo's two displays. For every scene, the test creates a `.ready` file, and continues once the `.png` file next to it exists.
- [`process_screenshot.swift`](process_screenshot.swift) places the README's images in the device frame, and removes the alpha channel of the App Store ones.
