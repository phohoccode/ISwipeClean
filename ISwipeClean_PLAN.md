# ISwipeClean — Kế hoạch triển khai & Đặc tả chức năng (SwiftUI Liquid Glass)

> **Ngày tạo:** 2026-12-31 (`+07:00`)  
> **Thư mục làm việc:** `d:\Project\Tester`  
> **Ngôn ngữ giao tiếp:** Tiếng Việt  
> **Mockup UI đã duyệt (tham chiếu bố cục):** `ISwipeClean_UI_Mockup.html` (Tinder stack lộ 2 thẻ sau ở cạnh dưới, nổi lên theo thời gian thực khi kéo)

---

## 1. Tổng quan dự án & Môi trường

- **Tên ứng dụng (đề xuất):** `ISwipeClean` *(1 app độc lập, không gộp vào `IClipVault`)*
- **Bundle ID đề xuất:** `com.phohoccode.iswipeclean`
- **Số target / App ID:** **1 target duy nhất = 1 App ID** (không cần Extension → rất gọn cho Apple ID miễn phí, tối đa 3 app sideload song song).
- **Quyền riêng tư:** **100% Offline**, không kết nối internet, không quảng cáo, không thu thập dữ liệu.
- **Deployment Target:** **`iOS 26.0`** (dùng thẳng SwiftUI **Liquid Glass** native, chạy mượt trên iPhone đích đang chạy iOS 27.4).

### Môi trường thực tế đã xác minh
- **Thiết bị đích:** iPhone `Phở` (`iPhone15,2` — iPhone 14 Pro, màn hình ProMotion 120Hz), OS **`27.4`** (Build `24D5036l`), UDID `00008120-001164691462201E`, đã pair USB, **Developer Mode đã bật**.
- **Máy tính Windows:** có sẵn `git`, `gh` CLI, **Sideloadly** (`C:\Users\Pho\AppData\Local\Sideloadly`), **`pymobiledevice3` 11.74.0** (xem syslog/crash/chụp màn hình qua USB để debug).
- **Quy trình build:** Không có Mac/Xcode trên Windows → dùng **XcodeGen (`project.yml`)** + **GitHub Actions (`macos-26` / Xcode 26 / iOS 26 SDK)** build unsigned `.ipa` (`CODE_SIGNING_ALLOWED=NO`) → tải về ký & cài bằng **Sideloadly**.
- **Lưu ý quota GitHub Actions:** Repo **Public** miễn phí không giới hạn phút `macos-26`; repo **Private** tài khoản Free bị tính hệ số ~10× (~190–200 phút macOS thực tế/tháng) → nên dùng `workflow_dispatch` hoặc gom thay đổi trước khi push.

---

## 2. Nguyên tắc thiết kế: Apple Clean + SwiftUI Liquid Glass (iOS 26+)

Thiết kế tuân thủ chuẩn **Human Interface Guidelines (HIG) iOS 26+**: tối giản, ưu tiên nội dung ảnh/video sắc nét, tuyệt đối không nhồi màu hay hiệu ứng rối mắt.

### Quy tắc áp dụng Liquid Glass
1. **Content-First, Chrome-as-Glass:**
   - **Lớp nội dung** (ảnh, video, lưới ảnh, danh sách tháng) luôn hiển thị sạch, rõ, độ tương phản cao — **KHÔNG** bọc Liquid Glass lên từng dòng list hay từng ô thumbnail.
   - **Lớp điều hướng & điều khiển nổi** dùng **Liquid Glass** native của SwiftUI iOS 26:
     - `TabView` & `NavigationStack`: tự động nhận giao diện Liquid Glass nổi của hệ thống khi compile với iOS 26 SDK.
     - **Cụm nút thao tác Tinder dưới đáy** (`Undo`, `Xóa`, `Yêu thích`, `Giữ`): bọc trong `GlassEffectContainer(spacing: 16)` để các nút kính lỏng hòa quyện tự nhiên, gắn `.glassEffect(.regular.interactive(), in: .circle)` hoặc `.buttonStyle(.glass)` kèm tint nhẹ theo trạng thái.
     - **Huy hiệu nổi góc thẻ ảnh** (`HEIC`, `Video 4K • 0:42`, `284 MB`, icon `iCloud`, nút bật/tắt tiếng): dùng `.glassEffect(.regular, in: .capsule)` nhỏ gọn.
     - **Pill Giỏ xóa ở góc trên** & **Nút "Xóa X mục • Nhẹ Y GB"** nổi ở đáy màn hình Giỏ xóa: dùng `.buttonStyle(.glassProminent).tint(.red)` / `.glassEffect(.regular.interactive(), in: .capsule)`.
     - **Chuyển cảnh mượt:** dùng `glassEffectID(_:in:)` với `@Namespace` cho các nút/pill chuyển trạng thái khi cần.
2. **Icon & Typography chuẩn Apple:**
   - **100% SF Symbols** nét đồng bộ (`rectangle.stack`, `square.grid.2x2`, `trash`, `chart.bar`, `arrow.uturn.backward`, `xmark`, `heart.fill`, `checkmark`, `icloud`, `speaker.slash.fill`…). **Không dùng emoji làm icon UI.**
   - Số liệu dung lượng & bộ đếm dùng `.monospacedDigit()` để không nhảy chữ khi cập nhật.
   - Hỗ trợ đầy đủ **Dark Mode & Light Mode** tự động theo hệ thống, cộng với **Dynamic Type**.
3. **Vật lý xếp chồng thẻ chuẩn Tinder (Card Deck):**
   - Luôn render 3 thẻ trên cùng (`depth = 0, 1, 2`) trong `ZStack`, neo ở cạnh dưới (`anchor: .bottom`).
   - Thẻ sau lộ rõ thành từng lớp phía dưới thẻ trước:
     - `depth = 0`: `scale = 1.0`, `offsetY = 0`, `brightness = 0`
     - `depth = 1`: `scale = 0.945`, `offsetY = +13`, `brightness = -0.14`
     - `depth = 2`: `scale = 0.89`, `offsetY = +26`, `brightness = -0.26`
   - Khi kéo thẻ top (`DragGesture`), tính `dragProgress = min(1, hypot(dx, dy) / 140)` để **nội suy vị trí, tỉ lệ và độ sáng của thẻ 1 & 2 nổi dần lên theo thời gian thực**.
   - Hiện dấu đóng **XÓA** (đỏ), **GIỮ** (xanh lá), **YÊU THÍCH** (hồng) mờ dần theo biên độ kéo + phản hồi **Haptic** (`.sensoryFeedback`) khi vượt ngưỡng thả tay.

---

## 3. Đặc tả chức năng

### 3.1. Bản v1 (Cốt lõi — sạch, mượt, dùng hằng ngày ngay)

#### Tab 1: Duyệt (`BrowseView`)
- **Tổng quan nhanh:** Tổng dung lượng đã giải phóng, thanh tiến độ thư viện (*X / Y ảnh đã duyệt*).
- **Bộ lọc dọn nhanh (Quick Filters):**
  - **Lướt tất cả / Chưa duyệt:** tiếp tục đúng chỗ đang dở.
  - **Quẹt nhanh 20 ảnh:** chọn ngẫu nhiên 20 mục chưa duyệt để dọn trong 1 phút.
  - **Screenshots cũ:** lọc riêng `PHAssetMediaSubtype.photoScreenshot` (ưu tiên ảnh cũ > 14/30 ngày).
  - **Video nặng nhất:** lọc toàn bộ video sắp xếp theo dung lượng **lớn → nhỏ** để giải phóng GB cực nhanh.
  - **Ngày này năm xưa (*On This Day*):** lọc ảnh cùng ngày/tháng của các năm trước.
- **Danh sách theo tháng:** Gom toàn bộ thư viện theo *Tháng/Năm*, hiển thị số mục, tổng dung lượng (tính lười/cache) và % tiến độ đã duyệt của từng tháng (tháng xong hiện dấu tick xanh).

#### Tab 2: Quẹt (`SwipeDeckView`)
- **Thao tác vuốt 1 ngón tay:**
  - **Quẹt trái:** Đưa vào **Giỏ chờ xóa** (chưa đụng tới dữ liệu thật trong Photos).
  - **Quẹt phải:** **Giữ lại** và ghi nhớ vào danh sách *Đã duyệt* (lần sau mở app không lặp lại).
  - **Quẹt lên:** Đánh dấu **Yêu thích** (`isFavorite = true` trong Photos) + *Giữ lại*.
- **Cụm nút thao tác Liquid Glass dưới đáy:** `Undo` (hoàn tác nhiều bước liên tiếp), `Xóa`, `Yêu thích`, `Giữ`.
- **Hiển thị thông minh trên thẻ:**
  - Ảnh full-bleed bo góc (`26pt`), gradient mờ nhẹ ở đáy hiện tiêu đề/ngày giờ chụp, pill kính mờ góc trên hiện loại media (`HEIC`, `Live Photo`, `Screenshot`, `Video • 0:42`), icon `iCloud` (nếu bản gốc chưa ở trên máy) và **dung lượng thực (MB/GB)**.
  - **Video:** Tự động phát lặp tắt tiếng ngay trên thẻ trên cùng, có nút kính mờ nhỏ để bật/tắt tiếng.
  - **Soi chi tiết:** Nhấn giữ hoặc chạm biểu tượng phóng to để mở sheet zoom 2 ngón (`MagnifyGesture`) kiểm tra ảnh mờ/nhắm mắt trước khi quyết định.
- **Pill Giỏ xóa góc trên:** Hiển thị trực tiếp `số mục • tổng MB/GB`, chạm vào nhảy thẳng sang Tab *Giỏ xóa*.

#### Tab 3: Giỏ chờ xóa (`TrashBasketView`)
- **Lưới 3 cột** hiển thị toàn bộ ảnh/video đã quẹt trái kèm dung lượng từng tấm.
- **An toàn tuyệt đối:**
  - Chạm nút hoàn tác trên từng ô để khôi phục 1 tấm, hoặc bấm **Khôi phục hết**.
  - Ghi chú rõ ràng: ảnh sau khi xóa vẫn còn **30 ngày trong mục *Đã xóa gần đây*** của iPhone.
- **Xóa hàng loạt 1 lần:**
  - Nút Liquid Glass nổi đỏ ở đáy: `Xóa X mục • Giải phóng Y GB`.
  - Gọi `PHPhotoLibrary.shared().performChanges { PHAssetChangeRequest.deleteAssets(...) }` để iOS chỉ hiện **1 hộp thoại xác nhận hệ thống duy nhất** cho cả đợt.

#### Tab 4: Thống kê & Cài đặt (`StatsView`)
- **Thành tích offline:** Tổng dung lượng đã giải phóng (GB), tổng số ảnh đã xóa / đã giữ, chuỗi ngày dọn ảnh (streak).
- **Biểu đồ 7 ngày gần nhất** bằng **Swift Charts** (số mục đã duyệt mỗi ngày so với mục tiêu hằng ngày, ví dụ 20 ảnh/ngày).
- **Cài đặt gọn nhẹ:**
  - Chỉnh mục tiêu dọn ảnh mỗi ngày (10 / 20 / 50).
  - Bật/tắt tự phát video trên thẻ & bật/tắt phản hồi rung Haptic.
  - Kiểm tra trạng thái quyền Ảnh (*Đầy đủ* vs *Giới hạn* + nút mở Cài đặt iPhone).
  - Nút **Đặt lại lịch sử "Đã duyệt"** (cho phép quẹt lại toàn bộ thư viện nếu muốn).

### 3.2. Bản v2 (Nâng cấp sau khi v1 ổn định)
- **Gom ảnh chụp trùng / na ná nhau (Similar Finder):** Dùng Apple `Vision` (`VNGenerateImageFeaturePrintRequest`) chạy offline 100%, hiển thị so sánh 2–4 tấm + chấm độ nét để giữ 1 tấm đẹp nhất, xóa phần còn lại.
- **Lọc ảnh mờ / rung tay / quá tối.**
- **Vuốt lên chọn Album** (ngoài *Yêu thích*).
- **So sánh 2 tấm song song** khi phân vân.

---

## 4. Kiến trúc kỹ thuật & Tối ưu hiệu năng (PhotoKit)

### Cấu trúc thư mục dự án
```text
ISwipeClean/
├── project.yml                         # Cấu hình XcodeGen (iOS 26.0, Swift 6)
├── .github/workflows/build-ipa.yml     # GitHub Actions (macos-26 → unsigned .ipa)
├── Resources/
│   ├── Info.plist                      # NSPhotoLibraryUsageDescription
│   └── Assets.xcassets/                # AppIcon + AccentColor
└── Sources/
    ├── App/
    │   ├── ISwipeCleanApp.swift        # Entry point + TabView Liquid Glass
    │   └── RootTabView.swift
    ├── Models/
    │   ├── MediaItem.swift             # Wrapper nhẹ quanh PHAsset + metadata
    │   ├── DeckFilter.swift            # All / Month / Screenshots / HeavyVideo / Quick20 / OnThisDay
    │   ├── CleanupStats.swift          # GB freed, daily logs, streak
    │   └── SwipeDecision.swift         # Undo stack item
    ├── Services/
    │   ├── PhotoLibraryService.swift   # PHPhotoLibrary, fetch, batch delete, favorite
    │   ├── MediaLoaderService.swift    # PHCachingImageManager + preheat + AVPlayerItem
    │   ├── AssetSizeCache.swift        # Actor đọc fileSize từ PHAssetResource & cache RAM/disk
    │   └── LocalStore.swift            # Lưu JSON nguyên tử (reviewedIDs, trashIDs, stats)
    ├── ViewModels/
    │   ├── LibraryViewModel.swift      # Quản lý quyền, danh sách tháng, bộ lọc, stats
    │   └── SwipeDeckViewModel.swift    # Quản lý deck, swipe, undo stack, preheat
    └── Views/
        ├── Browse/
        │   └── BrowseView.swift
        ├── Swipe/
        │   ├── SwipeDeckView.swift     # Tinder ZStack + real-time under-card interpolation
        │   ├── MediaCardView.swift     # Full-bleed image/video + Liquid Glass badges
        │   ├── CardVideoView.swift     # AVPlayerLayer nhẹ, chỉ chạy cho thẻ depth == 0
        │   ├── ActionDockView.swift    # GlassEffectContainer(spacing: 16) + 4 nút tròn
        │   └── ZoomPreviewSheet.swift  # Zoom 2 ngón soi nét
        ├── Trash/
        │   └── TrashBasketView.swift   # Grid 3 cột + batch delete CTA
        ├── Stats/
        │   └── StatsView.swift         # Swift Charts + Settings gọn
        └── Components/
            ├── PermissionView.swift    # Màn hình xin quyền đẹp khi chưa cấp/Limited
            └── SizeFormatter.swift     # Format MB/GB chuẩn
```

### Các điểm bắt buộc xử lý kỹ để app mượt 120Hz & không crash
1. **Không bao giờ load full 48MP khi quẹt:** Dùng `PHCachingImageManager` request kích thước khoảng `screenWidth * scale` (~1200px) với `deliveryMode = .opportunistic` + preheat sẵn 4 thẻ kế tiếp, hủy request khi thẻ bị quẹt đi. Chỉ load `.highQualityFormat` khi người dùng mở *ZoomPreviewSheet*.
2. **Tối ưu Video `AVPlayer`:** Chỉ giữ tối đa **1 `AVPlayer`** đang chạy cho thẻ trên cùng (`depth == 0`), tạm dừng và giải phóng ngay khi đổi thẻ hoặc rời tab *Quẹt*.
3. **Tính dung lượng không khóa Main Thread:** Dùng Swift `actor` (`AssetSizeCache`) đọc `PHAssetResource.assetResources(for:).first?.value(forKey: "fileSize")` trên background task, lưu cache để lướt siêu nhanh.
4. **Dữ liệu bền vững & tự dọn rác:** Khi mở app, đối chiếu `pendingTrashIDs` với `PHAsset.fetchAssets(withLocalIdentifiers:)` để tự lọc bỏ những ảnh người dùng đã tự xóa ngoài app Photos.
5. **Xử lý quyền Photo Library chuẩn chỉnh:** Hỗ trợ đủ `.authorized`, `.limited` (hiển thị banner nhỏ gợi ý mở Full Access để dọn đủ thư viện), `.denied`/`.restricted` (nút mở Settings).

---

## 5. Kế hoạch triển khai theo từng giai đoạn

### Giai đoạn 1 — Khung dự án & Pipeline build `.ipa`
- Chốt tên repo GitHub (Public hoặc Private) và Bundle ID (`com.phohoccode.iswipeclean`).
- Tạo `project.yml` (XcodeGen, `IPHONEOS_DEPLOYMENT_TARGET: 26.0`, Swift 6) và `Resources/Info.plist` + AppIcon tối giản.
- Tạo `.github/workflows/build-ipa.yml` chạy trên `macos-26`: cài `xcodegen`, sinh `.xcodeproj`, chạy `xcodebuild` (`CODE_SIGNING_ALLOWED=NO`), đóng gói `Payload/ISwipeClean.app` thành `ISwipeClean-unsigned.ipa` và upload Artifact.

### Giai đoạn 2 — Tầng PhotoKit, Cache & Lưu trữ cục bộ
- Implement `LocalStore` (lưu `reviewedIDs`, `pendingTrashIDs`, `CleanupStats`, `dailyGoal`).
- Implement `PhotoLibraryService` (xin quyền, fetch theo tháng, Screenshots, Video nặng, Quick 20, On This Day, batch delete, toggle favorite).
- Implement `MediaLoaderService` (`PHCachingImageManager` + preheat) và `AssetSizeCache`.

### Giai đoạn 3 — Màn hình Quẹt cốt lõi (Liquid Glass + Tinder Stack)
- Implement `SwipeDeckViewModel` (quẹt trái/phải/lên, Undo stack nhiều bước, lọc tự động ảnh đã duyệt).
- Implement `SwipeDeckView`, `MediaCardView`, `CardVideoView`, `ActionDockView` (`GlassEffectContainer`) và `ZoomPreviewSheet`.
- Tinh chỉnh nội suy chuyển động thẻ sau nổi lên theo thời gian thực + Haptics.

### Giai đoạn 4 — Hoàn thiện 3 màn hình còn lại
- Implement `BrowseView` (tổng quan, bộ lọc nhanh, danh sách tháng + tiến độ).
- Implement `TrashBasketView` (lưới 3 cột, khôi phục 1/tất cả, nút xóa 1 đợt).
- Implement `StatsView` (Swift Charts 7 ngày, tổng GB giải phóng, streak, cài đặt).
- Implement `PermissionView` và kiểm tra Dark/Light Mode.

### Giai đoạn 5 — Build, Cài máy thật & Tinh chỉnh
- Push lên GitHub → theo dõi build trên `macos-26` (sửa ngay nếu có lỗi Swift 6 concurrency hoặc API iOS 26 SDK).
- Tải `ISwipeClean-unsigned.ipa` → ký & cài qua **Sideloadly** vào iPhone `Phở`.
- Kiểm thử thực tế trên máy thật: quẹt ảnh/video/iCloud, Undo, xóa 1 đợt; dùng `pymobiledevice3` (chụp màn hình / xem syslog / crash) nếu cần chỉnh UI hoặc sửa lỗi.

---

## 6. Prompt gợi ý để bắt đầu triển khai ở session mới

```text
Hãy đọc file d:\Project\Tester\ISwipeClean_PLAN.md để nắm toàn bộ kế hoạch, thiết kế SwiftUI Liquid Glass (iOS 26+) và đặc tả chức năng của ứng dụng ISwipeClean.
Sau khi đọc xong, hãy xác nhận nhanh với tôi tên app / Bundle ID / chế độ repo GitHub (Public hay Private) và thư mục tạo project, rồi bắt đầu triển khai lần lượt từ Giai đoạn 1 đến Giai đoạn 5 (XcodeGen + SwiftUI Liquid Glass + PhotoKit + GitHub Actions macos-26 build unsigned .ipa).
```
