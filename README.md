<div align="center">
  <img src="Resources/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png" alt="ISwipeClean app icon" width="96" height="96" />
  <h1>ISwipeClean</h1>
  <p><strong>Local-first, 100% offline iOS photo & video library cleaner with SwiftUI Liquid Glass.</strong></p>
  <p>
    Clean thousands of photos and videos with 120Hz Tinder-style card swiping, on-device Apple Vision similar photo clustering, blurry shot detection, and safe one-dialog batch deletion — with zero cloud servers or third-party dependencies.
  </p>

  <p>
    <a href="https://github.com/phohoccode/ISwipeClean/releases/latest">
      <img src="https://img.shields.io/github/v/release/phohoccode/ISwipeClean?color=007AFF" alt="Latest Release" />
    </a>
    <a href="https://github.com/phohoccode/ISwipeClean/actions/workflows/build-ipa.yml">
      <img src="https://github.com/phohoccode/ISwipeClean/actions/workflows/build-ipa.yml/badge.svg" alt="Build Unsigned IPA" />
    </a>
    <img src="https://img.shields.io/badge/platform-iOS%2026.0%2B-007AFF" alt="Platform: iOS 26.0+" />
    <img src="https://img.shields.io/badge/Swift-6%20%2F%20SwiftUI-F05138" alt="Swift 6 / SwiftUI" />
    <img src="https://img.shields.io/badge/license-Unspecified-lightgrey" alt="License: Unspecified" />
  </p>

  <p>
    <strong>English</strong> | <a href="README.vi.md">Tiếng Việt</a>
  </p>

  <p>
    <a href="https://github.com/phohoccode/ISwipeClean/releases/latest">Download IPA</a> ·
    <a href="#key-features">Features</a> ·
    <a href="#compatibility--requirements">Compatibility</a> ·
    <a href="#installation">Installation</a> ·
    <a href="#architecture-overview">Architecture</a> ·
    <a href="#known-limitations">Limitations</a>
  </p>
</div>

---

## Overview

Cleaning a large iPhone photo library manually in Apple Photos is tedious, and most App Store cleaner apps rely on subscriptions, ads, or remote analytics. **ISwipeClean** is a lightweight, local-only photo and video cleaner built entirely with Apple system frameworks (`SwiftUI`, `Photos`, `PhotosUI`, `AVFoundation`, `Vision`, `Charts`) and zero third-party runtime dependencies.

It is designed for personal iOS users and sideloaders—including users on Windows without a Mac—who want a fast, Apple-clean **iOS 26 Liquid Glass** experience while keeping all media strictly on-device.

## Key Features

All features below are available in the latest stable release ([`v2.0.0`](https://github.com/phohoccode/ISwipeClean/releases/latest), build `5` in [`project.yml`](project.yml)).

### Browse & On-Device AI Smart Cleanup (`BrowseView` & `SimilarPhotosView`)
- **Similar & Duplicate Photos (Apple Vision):** Uses `VNGenerateImageFeaturePrintRequest` inside an off-main-thread `autoreleasepool` pipeline to cluster near-identical shots taken within a chronological window, scores sharpness with a grayscale Laplacian filter, highlights the **Best Shot**, and stages redundant duplicates to the Trash Basket in one tap.
- **Blurry & Too Dark Detector:** Offline sharpness & luminance analysis surfaces shaky, out-of-focus, and accidental pocket shots directly into a dedicated swipe queue.
- **Quick Filters with Storage Estimates:** Includes *Swipe All*, *Quick 20 Sprint*, *Old Screenshots* (oldest first), *Heaviest Videos* (sorted largest → smallest), and *On This Day*, with lazily cached total MB/GB displayed on each row.
- **By Month & By Album Switcher:** Track cleanup progress per month or clean specific user albums and curated smart albums (*Favorites*, *Selfies*, *Live Photos*, *Bursts*, *Panoramas*, *Slo-mo*, *Time-lapse*).

### 120Hz Swipe Deck (`SwipeDeckView`)
- **Tinder-Style 3-Card Physics:** Smooth 120Hz card stack with real-time under-card elevation interpolation, zero-jerk handoff (`withTransaction` + `@GestureState`), directional stamps (**DELETE**, **KEEP**, **FAVORITE**), haptic feedback, and rapid-tap responsive Liquid Glass action dock (`Undo`, `Delete`, `Favorite`, `Keep`).
- **Multi-Step Undo:** Restores previous cards to the top of the deck and accurately reverts `isFavorite` state in Apple Photos.
- **Side-by-Side Compare Mode (`CompareSheetView`):** Compare two consecutive cards with automatic sharpness detection (`Sharper` badge), vertical/horizontal layout toggle, and 1-tap Keep/Trash decisions.
- **Press & Hold Live Photos (`CardLivePhotoView`):** Hold any Live Photo card to play native `PHLivePhotoView` motion right on the deck; tap the zoom icon for 5× pinch-to-zoom inspection (`ZoomPreviewSheet`).
- **Auto-Playing Muted Videos (`CardVideoView`):** Lightweight single-`AVPlayer` loop strictly on the active top card with a Liquid Glass mute/unmute toggle.

### Safe Trash Basket (`TrashBasketView`)
- **Staging Before Deletion:** Swiping left never touches your Photo Library until you confirm deletion inside the Trash Basket.
- **3-Column Inspection Grid:** Tap any thumbnail to zoom-inspect before deleting, restore individual items in one tap, or *Restore All* via a centered confirmation alert.
- **Single iOS Confirmation Dialog:** Executes one batch `PHPhotoLibrary.shared().performChanges` call so iOS prompts once for all staged items (deleted assets remain in Apple Photos' *Recently Deleted* album for 30 days), followed by a subtle Lo-Fi Rhodes chime (`AVAudioSession .ambient`, respects the mute switch and mixes cleanly over background music).

### Stats & Dedicated Settings (`StatsView` & `SettingsView`)
- **Offline Analytics:** Displays total storage freed (credited only after iOS confirms actual deletion), deleted/kept totals, active cleanup streak, 7-day **Swift Charts** progress against your daily goal, **Library Breakdown** (Photos / Videos / Screenshots / Favorites), and **Personal Insights** (Best Cleanup Day, 7-day daily average, all-time reviewed).
- **Dedicated Settings Sheet:** Accessible via the gear icon in Stats — configure daily goal (`10 / 20 / 50`), instant **Vietnamese / English / System** language switching, video autoplay, haptics, sound effects, Photo Library permission management, and reviewed-history reset.

## Compatibility & Requirements

| Requirement | Details |
|---|---|
| **Supported OS** | iOS 26.0+ (iPhone and iPad, `TARGETED_DEVICE_FAMILY: "1,2"`) |
| **Bundle ID & Targets** | `com.phohoccode.iswipeclean` — **1 target = 1 App ID** (no extensions) |
| **Build Toolchain** | Xcode 26 (`macos-15-intel` GitHub Actions runner with `Xcode_26*.app`) + [XcodeGen](https://github.com/yonaskolb/XcodeGen) |
| **Runtime Dependencies** | None — 100% Apple native frameworks (`SwiftUI`, `Photos`, `PhotosUI`, `AVFoundation`, `Vision`, `Charts`) |
| **Sideloading** | Signed & installed via [Sideloadly](https://sideloadly.io/) using a free or paid Apple ID |

## Installation

### Option 1: Sideload Prebuilt IPA (Windows / macOS — No Mac Required)
1. Download the latest `ISwipeClean-v*-unsigned.ipa` from [**GitHub Releases**](https://github.com/phohoccode/ISwipeClean/releases/latest) (or the latest artifact from [**GitHub Actions**](https://github.com/phohoccode/ISwipeClean/actions/workflows/build-ipa.yml)).
2. Open **Sideloadly**, connect your iPhone via USB, drag the `.ipa` file in, sign in with your Apple ID, and click **Start**.
3. On your iPhone:
   - **Trust Developer Certificate:** *Settings → General → VPN & Device Management → Trust*.
   - **Enable Developer Mode** (if prompted): *Settings → Privacy & Security → Developer Mode*.
   - **Grant Photo Access:** Open ISwipeClean and allow **Full Access** (Limited Access is also supported with an in-app picker banner).

### Option 2: Build from Source (macOS + Xcode 26)
```bash
git clone https://github.com/phohoccode/ISwipeClean.git
cd ISwipeClean
xcodegen generate
open ISwipeClean.xcodeproj
```
Select your development team in Signing & Capabilities and run on a physical iOS 26+ device.

## Architecture Overview

ISwipeClean uses a single iOS application target (**1 App ID**) written in **Swift 6** strict concurrency mode, keeping all heavy PhotoKit, file-size, and Apple Vision operations off the main thread.

```mermaid
flowchart TD
    subgraph UI["SwiftUI Liquid Glass Views (iOS 26+)"]
        Browse["BrowseView & SimilarPhotosView"]
        Swipe["SwipeDeckView, MediaCardView, CompareSheetView"]
        Trash["TrashBasketView & ZoomPreviewSheet"]
        Stats["StatsView & SettingsView"]
    end

    subgraph State["@MainActor Observable ViewModels"]
        LibVM["LibraryViewModel"]
        DeckVM["SwipeDeckViewModel"]
        L10n["AppLocalization (vi / en)"]
    end

    subgraph Services["Services & Background Actors (Swift 6)"]
        PhotoSvc["PhotoLibraryService (nonisolated performChanges & fetch)"]
        MediaSvc["MediaLoaderService (PHCachingImageManager + LivePhoto + AVPlayer)"]
        SizeCache["AssetSizeCache actor (PHAssetResource RAM + disk cache)"]
        SmartSvc["SmartAnalysisService actor (Apple Vision + Laplacian)"]
        Store["LocalStore actor (atomic state.json)"]
        SoundSvc["SoundEffectService (AVAudioSession .ambient)"]
    end

    Browse --> LibVM
    Swipe --> DeckVM
    Swipe --> LibVM
    Trash --> LibVM
    Stats --> LibVM

    LibVM --> PhotoSvc
    LibVM --> SizeCache
    LibVM --> SmartSvc
    LibVM --> Store
    LibVM --> SoundSvc
    DeckVM --> MediaSvc
```

## Known Limitations

- **Free Apple ID Signing Limit:** Certificates signed with a free Apple ID expire every **7 days** and require refreshing via Sideloadly (1 App ID slot used).
- **iCloud Photos (*Optimize iPhone Storage*):** While ISwipeClean makes zero third-party network requests, Apple's PhotoKit daemon (`isNetworkAccessAllowed = true`) may fetch full previews or videos from iCloud when viewing offloaded items. On-device Vision scanning strictly uses local cached thumbnails (`isNetworkAccessAllowed = false`) so scanning stays fast and offline.
- **No Automated XCTest Suite Yet:** GitHub Actions currently verifies XcodeGen project generation, Release `iphoneos` Swift 6 compilation with Xcode 26 SDK, `.ipa` packaging, and tagged GitHub Release publishing.

## License

**This repository currently does not include a `LICENSE` file.** Until an explicit license is added by the repository owner, all rights remain reserved and the source code is not licensed for redistribution or commercial use.
