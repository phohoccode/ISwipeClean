<div align="center">
  <img src="Resources/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png" alt="Biểu tượng ứng dụng ISwipeClean" width="96" height="96" />
  <h1>ISwipeClean</h1>
  <p><strong>Ứng dụng dọn thư viện Ảnh & Video 100% ngoại tuyến cho iOS với SwiftUI Liquid Glass.</strong></p>
  <p>
    Dọn hàng nghìn ảnh và video mượt mà 120Hz theo kiểu quẹt thẻ Tinder, gom ảnh chụp trùng bằng Apple Vision trên máy, lọc ảnh mờ/tối và xóa hàng loạt an toàn trong 1 hộp thoại — không phụ thuộc đám mây hay thư viện bên thứ ba.
  </p>

  <p>
    <a href="https://github.com/phohoccode/ISwipeClean/releases/latest">
      <img src="https://img.shields.io/github/v/release/phohoccode/ISwipeClean?color=007AFF" alt="Phiên bản mới nhất" />
    </a>
    <a href="https://github.com/phohoccode/ISwipeClean/actions/workflows/build-ipa.yml">
      <img src="https://github.com/phohoccode/ISwipeClean/actions/workflows/build-ipa.yml/badge.svg" alt="Build Unsigned IPA" />
    </a>
    <img src="https://img.shields.io/badge/platform-iOS%2026.0%2B-007AFF" alt="Nền tảng: iOS 26.0+" />
    <img src="https://img.shields.io/badge/Swift-6%20%2F%20SwiftUI-F05138" alt="Swift 6 / SwiftUI" />
    <img src="https://img.shields.io/badge/license-Unspecified-lightgrey" alt="Giấy phép: Chưa chỉ định" />
  </p>

  <p>
    <a href="README.md">English</a> | <strong>Tiếng Việt</strong>
  </p>

  <p>
    <a href="https://github.com/phohoccode/ISwipeClean/releases/latest">Tải IPA</a> ·
    <a href="#tính-năng-chính">Tính năng</a> ·
    <a href="#tương-thích--yêu-cầu">Tương thích</a> ·
    <a href="#cài-đặt">Cài đặt</a> ·
    <a href="#tổng-quan-kiến-trúc">Kiến trúc</a> ·
    <a href="#giới-hạn-đã-biết">Giới hạn</a>
  </p>
</div>

---

## Tổng quan

Việc tự rà soát và xóa hàng nghìn ảnh/video trong ứng dụng Ảnh mặc định của iOS rất mất thời gian, trong khi đa số ứng dụng dọn ảnh trên App Store đều yêu cầu thuê bao trả phí, chứa quảng cáo hoặc theo dõi hành vi. **ISwipeClean** được xây dựng hoàn toàn bằng các framework gốc của Apple (`SwiftUI`, `Photos`, `PhotosUI`, `AVFoundation`, `Vision`, `Charts`) với 0 thư viện bên thứ ba.

Ứng dụng hướng tới người dùng iOS cá nhân và cộng đồng sideload—kể cả người dùng Windows không có máy Mac—muốn một trải nghiệm dọn ảnh chuẩn **Apple Clean + iOS 26 Liquid Glass** gọn nhẹ, nhanh 120Hz và giữ 100% dữ liệu trên thiết bị.

## Tính năng chính

Toàn bộ các tính năng bên dưới đều có sẵn trong bản phát hành ổn định mới nhất ([`v2.0.0`](https://github.com/phohoccode/ISwipeClean/releases/latest), build `5` trong [`project.yml`](project.yml)).

### Duyệt & Dọn thông minh bằng AI ngoại tuyến (`BrowseView` & `SimilarPhotosView`)
- **Gom ảnh chụp trùng & na ná nhau (Apple Vision):** Dùng `VNGenerateImageFeaturePrintRequest` chạy nền trong `autoreleasepool` nhẹ RAM để gom các cụm ảnh chụp giống nhau theo khung thời gian, kết hợp chấm điểm độ nét Laplacian để tự động đề xuất tấm **Nét nhất**, và cho phép đưa toàn bộ ảnh thừa vào Giỏ chờ xóa chỉ với 1 chạm.
- **Lọc ảnh mờ / rung / quá tối:** Phân tích độ nét & độ sáng ngoại tuyến để gom riêng ảnh chụp rung tay, mờ nét hoặc chụp nhầm trong túi quần vào hàng đợi quẹt nhanh.
- **Bộ lọc dọn nhanh kèm dung lượng ước tính:** Gồm *Lướt tất cả*, *Quẹt nhanh 20 ảnh*, *Screenshots cũ* (ưu tiên cũ nhất trước), *Video nặng nhất* (lớn → nhỏ) và *Ngày này năm xưa*, hiển thị sẵn tổng MB/GB ước tính trên từng bộ lọc.
- **Chuyển đổi Theo tháng & Theo Album:** Theo dõi % tiến độ dọn của từng tháng hoặc dọn riêng từng Album cá nhân và Smart Album (*Yêu thích*, *Selfie*, *Live Photos*, *Chụp liên tiếp*, *Toàn cảnh*, *Quay chậm*, *Tua nhanh*).

### Màn hình Quẹt 120Hz (`SwipeDeckView`)
- **Vật lý chồng 3 thẻ chuẩn Tinder:** Chồng thẻ nổi lên theo thời gian thực 120Hz, bàn giao thẻ mượt tuyệt đối không giựt (`withTransaction` + `@GestureState`), dấu đóng **XÓA / GIỮ / YÊU THÍCH**, phản hồi rung Haptic và cụm 4 nút Liquid Glass (`Undo`, `Xóa`, `Yêu thích`, `Giữ`) phản hồi tức thì kể cả khi bấm nhanh liên tiếp.
- **Hoàn tác nhiều bước (Undo):** Đưa thẻ quay lại đỉnh chồng và khôi phục chính xác trạng thái `isFavorite` trong ứng dụng Ảnh.
- **So sánh 2 tấm song song (`CompareSheetView`):** So sánh trực tiếp 2 ảnh liền kề kèm tự chấm độ nét (gắn nhãn **Nét hơn**), chuyển bố cục trên-dưới ↔ trái-phải và 4 nút quyết định 1 chạm.
- **Nhấn giữ phát Live Photo (`CardLivePhotoView`):** Nhấn giữ trực tiếp trên thẻ Live Photo để xem chuyển động qua `PHLivePhotoView`; chạm nút phóng to góc trên để soi nét 5× bằng 2 ngón tay (`ZoomPreviewSheet`).
- **Tự phát video tắt tiếng (`CardVideoView`):** Giữ duy nhất 1 `AVPlayer` nhẹ lặp lại trên thẻ trên cùng kèm nút kính mờ bật/tắt tiếng.

### Giỏ chờ xóa an toàn (`TrashBasketView`)
- **Gom trước, xóa sau:** Quẹt trái chỉ đưa ảnh vào Giỏ chờ xóa chứ chưa đụng vào dữ liệu thật trong Ảnh.
- **Lưới 3 cột kiểm tra lại:** Chạm từng ảnh để phóng to xem kỹ, khôi phục nhanh từng tấm 1 chạm hoặc bấm **Khôi phục hết** qua hộp thoại xác nhận căn giữa.
- **Xóa hàng loạt trong 1 hộp thoại iOS duy nhất:** Gọi 1 lệnh batch `PHPhotoLibrary.shared().performChanges` để iOS chỉ hỏi xác nhận 1 lần cho cả đợt (ảnh vẫn còn **30 ngày** trong mục *Đã xóa gần đây* của iPhone), kèm âm thanh Lo-Fi Rhodes êm dịu (`AVAudioSession .ambient`, tôn trọng nút gạt im lặng và không ngắt nhạc nền).

### Thống kê & Cài đặt riêng biệt (`StatsView` & `SettingsView`)
- **Thống kê ngoại tuyến:** Tổng dung lượng đã giải phóng (chỉ cộng sau khi iOS xác nhận xóa thật), tổng số ảnh đã xóa/đã giữ, chuỗi ngày dọn ảnh, biểu đồ **Swift Charts 7 ngày** kèm mục tiêu hằng ngày, **Phân tích thư viện** (Ảnh chụp / Video / Screenshots / Yêu thích) và **Kỷ lục & Nhịp dọn**.
- **Sheet Cài đặt gọn gàng:** Mở từ nút bánh răng góc trên phải tab Thống kê — chỉnh mục tiêu mỗi ngày (`10 / 20 / 50`), chuyển ngôn ngữ trực tiếp **Tiếng Việt / English / Theo hệ thống**, bật/tắt tự phát video, rung Haptic, âm thanh hiệu ứng, kiểm tra quyền Ảnh và đặt lại lịch sử *Đã duyệt*.

## Tương thích & Yêu cầu

| Yêu cầu | Chi tiết |
|---|---|
| **Hệ điều hành hỗ trợ** | iOS 26.0+ (iPhone và iPad, `TARGETED_DEVICE_FAMILY: "1,2"`) |
| **Bundle ID & Target** | `com.phohoccode.iswipeclean` — **1 target = 1 App ID** (không kèm Extension) |
| **Công cụ biên dịch** | Xcode 26 (runner `macos-15-intel` trên GitHub Actions với `Xcode_26*.app`) + [XcodeGen](https://github.com/yonaskolb/XcodeGen) |
| **Thư viện bên thứ ba** | Không — 100% framework gốc Apple (`SwiftUI`, `Photos`, `PhotosUI`, `AVFoundation`, `Vision`, `Charts`) |
| **Cài đặt Sideload** | Ký & cài qua [Sideloadly](https://sideloadly.io/) bằng Apple ID miễn phí hoặc trả phí |

## Cài đặt

### Cách 1: Cài file `.ipa` dựng sẵn qua Sideloadly (Windows / macOS — Không cần Mac)
1. Tải file `ISwipeClean-v*-unsigned.ipa` mới nhất tại [**GitHub Releases**](https://github.com/phohoccode/ISwipeClean/releases/latest) (hoặc artifact mới nhất tại [**GitHub Actions**](https://github.com/phohoccode/ISwipeClean/actions/workflows/build-ipa.yml)).
2. Mở **Sideloadly**, cắm iPhone qua USB, kéo file `.ipa` vào, đăng nhập Apple ID rồi bấm **Start**.
3. Thiết lập trên iPhone sau khi cài:
   - **Tin cậy chứng chỉ nhà phát triển:** *Cài đặt → Cài đặt chung → Quản lý VPN & Thiết bị → Tin cậy*.
   - **Bật Chế độ nhà phát triển** (nếu chưa bật): *Cài đặt → Quyền riêng tư & Bảo mật → Chế độ nhà phát triển*.
   - **Cấp quyền Ảnh:** Mở ISwipeClean và chọn **Truy cập đầy đủ** (ứng dụng cũng hỗ trợ chế độ Truy cập giới hạn kèm nút chọn thêm ảnh).

### Cách 2: Tự build từ mã nguồn (macOS + Xcode 26)
```bash
git clone https://github.com/phohoccode/ISwipeClean.git
cd ISwipeClean
xcodegen generate
open ISwipeClean.xcodeproj
```
Chọn Development Team trong mục Signing & Capabilities và chạy lên thiết bị iOS 26+.

## Tổng quan kiến trúc

ISwipeClean giữ gọn đúng **1 target iOS (1 App ID)** viết theo chuẩn **Swift 6** strict concurrency, tách toàn bộ thao tác nặng (đọc PhotoKit, tính dung lượng, quét Apple Vision) ra khỏi Main Thread.

```mermaid
flowchart TD
    subgraph UI["Giao diện SwiftUI Liquid Glass (iOS 26+)"]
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

    subgraph Services["Dịch vụ & Background Actors (Swift 6)"]
        PhotoSvc["PhotoLibraryService (nonisolated performChanges & fetch)"]
        MediaSvc["MediaLoaderService (PHCachingImageManager + LivePhoto + AVPlayer)"]
        SizeCache["AssetSizeCache actor (PHAssetResource RAM + disk cache)"]
        SmartSvc["SmartAnalysisService actor (Apple Vision + Laplacian)"]
        Store["LocalStore actor (state.json nguyên tử)"]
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

## Giới hạn đã biết

- **Giới hạn ký bằng Apple ID miễn phí:** Chứng chỉ có hạn **7 ngày** và cần gia hạn lại qua Sideloadly (chỉ tốn 1 slot App ID).
- **Ảnh iCloud (*Tối ưu dung lượng iPhone*):** ISwipeClean không gửi bất kỳ yêu cầu mạng bên thứ ba nào; tuy nhiên PhotoKit của hệ thống (`isNetworkAccessAllowed = true`) có thể tải bản xem trước/video từ iCloud khi bạn xem ảnh chỉ lưu trên đám mây. Riêng bộ quét Vision chỉ đọc thumbnail có sẵn trên máy (`isNetworkAccessAllowed = false`) để quét nhanh và ngoại tuyến hoàn toàn.
- **Chưa có bộ kiểm thử tự động (`XCTest`):** CI hiện xác minh bước sinh project bằng XcodeGen, biên dịch Release `iphoneos` Swift 6 trên Xcode 26 SDK, đóng gói `.ipa` và phát hành GitHub Release theo tag `v*`.

## Giấy phép

**Repository hiện chưa có tệp giấy phép (`LICENSE`).** Cho đến khi chủ sở hữu dự án bổ sung giấy phép chính thức, mọi quyền vẫn thuộc về chủ sở hữu mã nguồn và dự án chưa được cấp phép mã nguồn mở để phân phối lại hoặc sử dụng thương mại.
