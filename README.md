<div align="center">
  <img src="Resources/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png" alt="ISwipeClean app icon" width="96" height="96" />
  <h1>ISwipeClean</h1>
  <p><strong>Local-first, 100% offline iOS photo & video library cleaner with SwiftUI Liquid Glass.</strong></p>
  <p>
    Clean tens of thousands of photos and videos at 120Hz with Tinder-style card swiping, on-device Apple Vision similar photo clustering, blurry shot detection, SQLite WAL persistence, and safe one-dialog batch deletion — with zero cloud servers or third-party dependencies.
  </p>

  <p>
    <a href="https://github.com/phohoccode/ISwipeClean/releases/latest">
      <img src="https://img.shields.io/github/v/release/phohoccode/ISwipeClean?color=007AFF" alt="Latest Release" />
    </a>
    <a href="https://github.com/phohoccode/ISwipeClean/actions/workflows/build-ipa.yml">
      <img src="https://img.shields.io/github/actions/workflow/status/phohoccode/ISwipeClean/build-ipa.yml?label=Build%20%26%20Release%20Gate" alt="Build & Release Gate" />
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
    <a href="#screenshots">Screenshots</a> ·
    <a href="#key-features">Features</a> ·
    <a href="#compatibility--requirements">Compatibility</a> ·
    <a href="#installation">Installation</a> ·
    <a href="#architecture-overview">Architecture</a> ·
    <a href="#known-limitations">Limitations</a>
  </p>

  <br />
  <img src="docs/images/01-hero-overview.jpg" alt="ISwipeClean — iOS 26 Liquid Glass Overview" width="100%" />
</div>

---

## Overview

Cleaning a large iPhone photo library manually in Apple Photos is tedious, and most App Store cleaner apps rely on subscriptions, ads, or remote analytics. **ISwipeClean** is a lightweight, local-only photo and video cleaner built entirely with Apple system frameworks (`SwiftUI`, `Photos`, `PhotosUI`, `AVFoundation`, `Vision`, `Charts`, `libsqlite3`) and zero third-party runtime dependencies.

Engineered for **10,000 – 100,000+ photo & video libraries**, it delivers an Apple-clean **iOS 26 Liquid Glass** experience at 120Hz while keeping every single photo strictly on-device.

## Screenshots

<table>
  <tr>
    <td align="center" width="50%">
      <img src="docs/images/02-swipe-tinder-120hz.jpg" alt="120Hz Tinder-style Swipe Deck" width="100%" />
      <br />
      <sub><strong>120Hz Swipe Deck</strong> — Left to Trash, Right to Keep, Up to Favorite</sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/images/03-vision-ai-smart-clean.jpg" alt="Apple Vision Offline AI Similar & Blurry Cleanup" width="100%" />
      <br />
      <sub><strong>Apple Vision Offline AI</strong> — Scoped Similar Clustering &amp; Blurry Detection</sub>
    </td>
  </tr>
  <tr>
    <td align="center" width="50%">
      <img src="docs/images/04-trash-basket-safe.jpg" alt="Safe Trash Basket with 30-day recovery" width="100%" />
      <br />
      <sub><strong>Safe Trash Basket</strong> — Review Before One-Tap Batch Deletion</sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/images/05-browse-stats-scale.jpg" alt="Analytics, 7-Day Chart & 100k Scale Engine" width="100%" />
      <br />
      <sub><strong>Browse &amp; Analytics</strong> — SQLite WAL &amp; O(1) Engine for 100k+ Libraries</sub>
    </td>
  </tr>
</table>

## Key Features

All features below are available in the latest stable release ([`v2.1.0`](https://github.com/phohoccode/ISwipeClean/releases/latest), build `8` in [`project.yml`](project.yml)).

### Browse & On-Device AI Smart Cleanup (`BrowseView` & `SimilarPhotosView`)
- **Similar & Duplicate Photos (Apple Vision):** Uses `VNGenerateImageFeaturePrintRequest` inside a sliding-window 50-photo chunked pipeline to cluster near-identical shots, scores sharpness with a grayscale Laplacian filter, highlights the **Best Shot**, and stages redundant duplicates to the Trash Basket in one tap.
- **Scan Scope, Checkpoints & Thermal Guard:** Choose between **Last 30 Days**, **Last 1 Year (default)**, or **All Library**; ACID SQLite checkpoints enable instant **Pause / Resume / Crash Recovery**, and automatic pause on `.critical` thermal state protects device thermals without losing progress or accuracy.
- **Blurry & Too Dark Detector:** Dedicated fast Laplacian sharpness & luminance scan surfaces shaky, out-of-focus, and accidental pocket shots directly into a swipe queue.
- **Quick Filters with Storage Estimates:** Includes *Swipe All*, *Quick 20 Sprint*, *Old Screenshots* (oldest first), *Heaviest Videos* (instant heuristic + SQLite cached sorting), and *On This Day*.
- **By Month & By Album Switcher:** Track cleanup progress per month or clean specific user albums and curated smart albums (*Favorites*, *Selfies*, *Live Photos*, *Bursts*, *Panoramas*, *Slo-mo*, *Time-lapse*).

### 120Hz Swipe Deck (`SwipeDeckView`)
- **O(1) Cursor Deck & Tinder 3-Card Physics:** Smooth 120Hz card stack (`0.03 ms` per swipe even at 100,000 items) with real-time under-card elevation interpolation, zero-jerk handoff (`withTransaction` + `@GestureState`), directional stamps (**DELETE**, **KEEP**, **FAVORITE**), haptic feedback, and rapid-tap responsive Liquid Glass action dock (`Undo`, `Delete`, `Favorite`, `Keep`).
- **100-Step Undo Across Compactions:** Restores previous cards to the top of the deck in exact LIFO order and accurately reverts `isFavorite` state in Apple Photos.
- **Side-by-Side Compare Mode (`CompareSheetView`):** Compare two consecutive cards with automatic sharpness detection (`Sharper` badge), vertical/horizontal layout toggle, and uniform 46pt Liquid Glass decision buttons.
- **Press & Hold Live Photos (`CardLivePhotoView`):** Hold any Live Photo card to play native `PHLivePhotoView` motion right on the deck; tap zoom for 5× pinch-to-zoom inspection (`ZoomPreviewSheet`).
- **Auto-Playing Muted Videos (`CardVideoView`):** Lightweight single-`AVPlayer` loop strictly on the active top card with a high-priority mute/unmute toggle.

### Safe Trash Basket (`TrashBasketView`)
- **Staging Before Deletion:** Swiping left never touches your Photo Library until you confirm deletion inside the Trash Basket.
- **3-Column Inspection Grid:** Tap any thumbnail to zoom-inspect before deleting, restore individual items in one tap, or *Restore All* via a centered confirmation alert.
- **Single iOS Confirmation Dialog:** Executes one batch `PHPhotoLibrary.shared().performChanges` call so iOS prompts once for all staged items (deleted assets remain in Apple Photos' *Recently Deleted* album for 30 days), followed by a subtle Lo-Fi Rhodes chime (`AVAudioSession .ambient`).

### Stats & Dedicated Settings (`StatsView` & `SettingsView`)
- **Offline Analytics:** Displays total storage freed (credited only after iOS confirms actual deletion), deleted/kept totals, active cleanup streak, 7-day **Swift Charts** progress against your daily goal, **Library Breakdown** (Photos / Videos / Screenshots / Favorites), and **Personal Insights** (Best Cleanup Day, 7-day daily average, all-time reviewed).
- **Dedicated Settings Sheet:** Accessible via the gear icon in Stats — configure daily goal (`10 / 20 / 50`), instant **Vietnamese / English / System** language switching, video autoplay, haptics, sound effects, Photo Library permission management, and reviewed-history reset.

## Compatibility & Requirements

| Requirement | Details |
|---|---|
| **Supported OS** | iOS 26.0+ (iPhone and iPad, `TARGETED_DEVICE_FAMILY: "1,2"`) |
| **Bundle ID & Targets** | `com.phohoccode.iswipeclean` — **1 iOS app target = 1 App ID** (no extensions) |
| **Build Toolchain** | Xcode 26 (`macos-15-intel` GitHub Actions runner with `Xcode_26*.app`) + [XcodeGen](https://github.com/yonaskolb/XcodeGen) |
| **Runtime Dependencies** | None — 100% Apple native frameworks (`SwiftUI`, `Photos`, `PhotosUI`, `AVFoundation`, `Vision`, `Charts`, `libsqlite3`) |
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

ISwipeClean uses a single iOS application target (**1 App ID**) written in **Swift 6** strict concurrency mode, backed by an **SQLite + WAL** engine (`SQLiteDatabase`) and O(1) incremental indexing so 100,000+ item libraries stay fluid at 120Hz.

```mermaid
flowchart TD
    subgraph UI["SwiftUI Liquid Glass Views (iOS 26+)"]
        Browse["BrowseView & SimilarPhotosView"]
        Swipe["SwipeDeckView, MediaCardView, CompareSheetView"]
        Trash["TrashBasketView & ZoomPreviewSheet"]
        Stats["StatsView & SettingsView"]
    end

    subgraph State["@MainActor Observable ViewModels"]
        LibVM["LibraryViewModel (O(1) Counters + Snapshot Race Guards)"]
        DeckVM["SwipeDeckViewModel (O(1) Cursor Deck + Compaction)"]
        L10n["AppLocalization (vi / en)"]
    end

    subgraph Services["Services & Background Actors (Swift 6)"]
        PhotoSvc["PhotoLibraryService (Incremental PHChange + Bounded LRU)"]
        MediaSvc["MediaLoaderService (PHCachingImageManager + LivePhoto + AVPlayer)"]
        SizeCache["AssetSizeCache actor (SQLite WAL + XPC Limiter)"]
        SmartSvc["SmartAnalysisService actor (Vision + Checkpoints + Thermal Guard)"]
        Store["LocalStore actor (SQLite WAL Delta Persistence)"]
        DB["SQLiteDatabase actor (libsqlite3 WAL + Auto-Migration)"]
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
    SizeCache --> DB
    SmartSvc --> DB
    Store --> DB
    DeckVM --> MediaSvc
```

## Known Limitations

- **Free Apple ID Signing Limit:** Certificates signed with a free Apple ID expire every **7 days** and require refreshing via Sideloadly (1 App ID slot used).
- **iCloud Photos (*Optimize iPhone Storage*):** While ISwipeClean makes zero third-party network requests, Apple's PhotoKit daemon (`isNetworkAccessAllowed = true`) may fetch full previews or videos from iCloud when viewing offloaded items. On-device Vision scanning strictly uses local cached thumbnails (`isNetworkAccessAllowed = false`) so scanning stays fast and offline.
- **Automated Release Gate Scope:** CI executes the `ISwipeCleanTests` suite (SQLite WAL, migration, crash recovery, cache invalidation, race guards, thermal pause/resume, and 10k/50k/100k `-O` benchmarks) on native macOS and validates full `iphoneos` Swift 6 Release compilation and `.ipa` packaging on Xcode 26 SDK.

## License

**This repository currently does not include a `LICENSE` file.** Until an explicit license is added by the repository owner, all rights remain reserved and the source code is not licensed for redistribution or commercial use.
