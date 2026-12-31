# ISwipeClean

A clean, 100% offline iOS photo & video library cleaner built with **SwiftUI Liquid Glass (iOS 26+)**, **Swift 6**, and **PhotoKit**.

## Features (v1)

- **100% Offline & Private:** No internet calls, no ads, no analytics. Everything stays on your iPhone.
- **Tinder-style Card Stack (120Hz):** Smooth 3-card stack with real-time under-card elevation interpolation, directional stamps, haptic feedback, multi-step Undo, auto-playing muted videos, and pinch-to-zoom inspection.
- **Smart Quick Filters & Monthly Buckets:** Swipe All, Quick 20 Sprint, Old Screenshots, Heaviest Videos (sorted largest → smallest), On This Day, and per-month progress tracking.
- **Safe Trash Basket:** Swiping left stages items without touching Photos until you confirm a single iOS batch deletion dialog (items remain in *Recently Deleted* for 30 days).
- **Offline Stats & Settings:** Freed storage counter, 7-day Swift Charts progress vs. daily goal, cleanup streak, and instant Vietnamese / English language switching.

## Build Unsigned `.ipa`

This project uses **XcodeGen** (`project.yml`) and **GitHub Actions (`macos-26`)** to produce an unsigned `.ipa` artifact (`ISwipeClean-unsigned.ipa`) ready for sideloading via Sideloadly.
