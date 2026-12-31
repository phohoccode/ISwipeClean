# ISwipeClean

<p align="center">
  <img src="docs/preview-banner.png" alt="ISwipeClean — Offline iOS 26 Photo & Video Cleaner" width="100%" />
</p>

<p align="center">
  <img src="https://img.shields.io/badge/iOS-26.0%2B-007AFF?style=flat-square&logo=apple&logoColor=white" alt="iOS 26+" />
  <img src="https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift 6" />
  <img src="https://img.shields.io/badge/UI-Liquid%20Glass-5856D6?style=flat-square" alt="SwiftUI Liquid Glass" />
  <img src="https://img.shields.io/badge/Privacy-100%25%20Offline-34C759?style=flat-square" alt="100% Offline" />
  <a href="https://github.com/phohoccode/ISwipeClean/releases">
    <img src="https://img.shields.io/github/v/release/phohoccode/ISwipeClean?style=flat-square&color=blue" alt="Latest Release" />
  </a>
</p>

**ISwipeClean** is a fast, minimalist, **100% offline** iOS photo & video library cleaner crafted with **SwiftUI Liquid Glass (iOS 26+)**, **Swift 6**, **PhotoKit**, and **Apple Vision**.

> 🇻🇳 **Tiếng Việt:** Ứng dụng dọn thư viện Ảnh & Video kiểu quẹt thẻ 120Hz chuẩn thiết kế Apple Liquid Glass (iOS 26+), hoạt động **100% ngoại tuyến**, không quảng cáo, không theo dõi. Hỗ trợ song ngữ **Tiếng Việt / English**.

---

## Features (v2.0.0)

### On-Device AI Smart Cleanup
- **Similar & Duplicate Photos (Apple Vision):** Uses `VNGenerateImageFeaturePrintRequest` + offline sharpness scoring to cluster near-identical shots, automatically recommends the sharpest **Best Shot**, and lets you stage redundant duplicates into the Trash Basket in one tap.
- **Blurry & Too Dark Detector:** Offline grayscale Laplacian variance & luminance analysis surfaces shaky, out-of-focus, and accidental pocket shots.
- **Browse by Month & by Album:** Track cleanup progress per month or clean specific iPhone albums & smart albums (Favorites, Selfies, Live Photos, Bursts, Panoramas, Slo-mo, Time-lapse).

### 120Hz Tinder-Style Card Deck
- **Fluid Gestures:** Swipe **Left** to stage for Trash, **Right** to Keep, **Up** to Favorite & Keep, with real-time 3-card elevation physics, haptics, and multi-step Undo (restores exact Favorite state).
- **Side-by-Side Compare Mode:** Tap the Compare icon on the top card to inspect two consecutive shots with automatic sharpness comparison and 1-tap Keep/Trash decisions.
- **Press & Hold Live Photos:** Hold any Live Photo card to play native Live Photo motion right on the deck; tap the zoom button for 5× pinch-to-zoom inspection.
- **Auto-Playing Muted Videos:** Smooth single-`AVPlayer` loop on the active top card with a Liquid Glass mute/unmute toggle.
- **Quick Filters with Storage Estimates:** Swipe All, Quick 20 Sprint, Old Screenshots, Heaviest Videos (sorted largest → smallest), and On This Day — with lazy-cached total storage shown right on each filter.

### Safe Trash Basket & Analytics
- **One-Dialog Batch Deletion:** Swiping left never touches Photos until you tap Delete in the Trash Basket (single native iOS confirmation dialog; items stay in *Recently Deleted* for 30 days) followed by a subtle Lo-Fi Rhodes chime.
- **Offline Stats & Dedicated Settings:** Freed storage hero counter, 7-day Swift Charts progress vs. daily goal, Library Breakdown bar (Photos / Videos / Screenshots / Favorites), Personal Insights (Best Day, 7-day avg, streak), and instant Vietnamese / English switching in the Settings sheet.

---

## Download & Install (Sideloadly — No Mac Required)

1. Go to [**Releases**](https://github.com/phohoccode/ISwipeClean/releases) and download the latest `ISwipeClean-v*-unsigned.ipa`.
2. Connect your iPhone to Windows/macOS and open **Sideloadly**.
3. Drag & drop the `.ipa` into Sideloadly, enter your Apple ID, and click **Start**.
4. On iPhone: **Settings → General → VPN & Device Management** → Trust your Apple ID certificate (requires **Developer Mode** enabled in Privacy & Security).

> **1 Target = 1 App ID:** ISwipeClean uses zero extensions, keeping your free Apple ID 3-app sideload limit clean.

---

## Build from Source

This repository uses **XcodeGen** (`project.yml`) and **GitHub Actions** (`.github/workflows/build-ipa.yml`) to build unsigned `.ipa` packages automatically on every push to `main` and publish Releases automatically on every `v*` tag.

```bash
# On macOS with Xcode 26+ and XcodeGen:
xcodegen generate
open ISwipeClean.xcodeproj
```

## Author

Built by [@phohoccode](https://github.com/phohoccode).
