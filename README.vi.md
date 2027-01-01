<div align="center">
  <img src="Resources/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png" alt="Biểu tượng ứng dụng ISwipeClean" width="96" height="96" />
  <h1>ISwipeClean</h1>
  <p><strong>Ứng dụng dọn thư viện Ảnh & Video 100% ngoại tuyến cho iOS với SwiftUI Liquid Glass.</strong></p>
  <p>
    Dọn hàng chục nghìn ảnh và video mượt mà 120Hz theo kiểu quẹt thẻ Tinder, gom ảnh chụp trùng bằng Apple Vision trên máy, lọc ảnh mờ/tối, lưu trữ SQLite WAL và xóa hàng loạt an toàn trong 1 hộp thoại — không phụ thuộc đám mây hay thư viện bên thứ ba.
  </p>

  <p>
    <a href="https://github.com/phohoccode/ISwipeClean/releases/latest">
      <img src="https://img.shields.io/github/v/release/phohoccode/ISwipeClean?color=007AFF" alt="Phiên bản mới nhất" />
    </a>
    <a href="https://github.com/phohoccode/ISwipeClean/actions/workflows/build-ipa.yml">
      <img src="https://img.shields.io/github/actions/workflow/status/phohoccode/ISwipeClean/build-ipa.yml?label=Build%20%26%20Release%20Gate" alt="Build & Release Gate" />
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
    <a href="#hình-ảnh-giao-diện">Hình ảnh</a> ·
    <a href="#tính-năng-chính">Tính năng</a> ·
    <a href="#tương-thích--yêu-cầu">Tương thích</a> ·
    <a href="#cài-đặt">Cài đặt</a> ·
    <a href="#tổng-quan-kiến-trúc">Kiến trúc</a> ·
    <a href="#giới-hạn-đã-biết">Giới hạn</a>
  </p>

  <br />
  <img src="docs/images/01-hero-overview.jpg" alt="ISwipeClean — Tổng quan giao diện iOS 26 Liquid Glass" width="100%" />
</div>

---

## Tổng quan

Việc tự rà soát và xóa hàng nghìn ảnh/video trong ứng dụng Ảnh mặc định của iOS rất mất thời gian, trong khi đa số ứng dụng dọn ảnh trên App Store đều yêu cầu thuê bao trả phí, chứa quảng cáo hoặc theo dõi hành vi. **ISwipeClean** được xây dựng hoàn toàn bằng các framework gốc của Apple (`SwiftUI`, `Photos`, `PhotosUI`, `AVFoundation`, `Vision`, `Charts`, `libsqlite3`) với 0 thư viện bên thứ ba.

Ứng dụng được tối ưu cho thư viện quy mô **10.000 – 100.000+ ảnh & video**, hướng tới người dùng iOS cá nhân và cộng đồng sideload—kể cả người dùng Windows không có máy Mac—muốn một trải nghiệm dọn ảnh chuẩn **Apple Clean + iOS 26 Liquid Glass** gọn nhẹ, nhanh 120Hz và giữ 100% dữ liệu trên thiết bị.

## Hình ảnh giao diện

<table>
  <tr>
    <td align="center" width="50%">
      <img src="docs/images/02-swipe-tinder-120hz.jpg" alt="Màn hình Quẹt 120Hz chuẩn Tinder" width="100%" />
      <br />
      <sub><strong>Quẹt thẻ 120Hz</strong> — Trái để Xóa, Phải để Giữ, Lên để Yêu thích</sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/images/03-vision-ai-smart-clean.jpg" alt="Dọn thông minh bằng Apple Vision AI ngoại tuyến" width="100%" />
      <br />
      <sub><strong>Apple Vision AI ngoại tuyến</strong> — Gom ảnh trùng theo phạm vi &amp; Lọc ảnh mờ</sub>
    </td>
  </tr>
  <tr>
    <td align="center" width="50%">
      <img src="docs/images/04-trash-basket-safe.jpg" alt="Giỏ chờ xóa an toàn 30 ngày" width="100%" />
      <br />
      <sub><strong>Giỏ chờ xóa an toàn</strong> — Xem lại trước khi xóa gom 1 chạm</sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/images/05-browse-stats-scale.jpg" alt="Thống kê 7 ngày & Kiến trúc SQLite WAL 100k ảnh" width="100%" />
      <br />
      <sub><strong>Duyệt &amp; Thống kê</strong> — Kiến trúc SQLite WAL &amp; Quẹt O(1) cho 100.000+ ảnh</sub>
    </td>
  </tr>
</table>

## Tính năng chính

Toàn bộ các tính năng bên dưới đều có sẵn trong bản phát hành ổn định mới nhất ([`v2.1.0`](https://github.com/phohoccode/ISwipeClean/releases/latest), build `8` trong [`project.yml`](project.yml)).

### Duyệt & Dọn thông minh bằng AI ngoại tuyến (`BrowseView` & `SimilarPhotosView`)
- **Gom ảnh chụp trùng & na ná nhau (Apple Vision):** Dùng `VNGenerateImageFeaturePrintRequest` chia lô trượt 50 ảnh siêu nhẹ RAM để gom các cụm ảnh chụp giống nhau theo khung thời gian, kết hợp chấm điểm độ nét Laplacian để tự động đề xuất tấm **Nét nhất**, và cho phép đưa toàn bộ ảnh thừa vào Giỏ chờ xóa chỉ với 1 chạm.
- **Chọn phạm vi quét, Checkpoint & Bảo vệ nhiệt độ:** Tùy chọn phạm vi **30 ngày**, **1 năm (mặc định)** hoặc **Tất cả**; lưu checkpoint SQLite ACID mỗi 50 ảnh giúp **Tạm dừng / Tiếp tục / Khôi phục sau khi tắt app**, đồng thời tự tạm dừng khi máy đạt mức nhiệt `.critical` để bảo vệ thiết bị mà không mất tiến độ hay độ chính xác.
- **Lọc ảnh mờ / rung / quá tối:** Quét độ nét & độ sáng Laplacian riêng biệt siêu nhanh để gom ảnh rung tay, mờ nét hoặc chụp nhầm trong túi quần vào hàng đợi quẹt.
- **Bộ lọc dọn nhanh kèm dung lượng ước tính:** Gồm *Lướt tất cả*, *Quẹt nhanh 20 ảnh*, *Screenshots cũ* (ưu tiên cũ nhất trước), *Video nặng nhất* (mở tức thì kết hợp cache SQLite) và *Ngày này năm xưa*.
- **Chuyển đổi Theo tháng & Theo Album:** Theo dõi % tiến độ dọn của từng tháng hoặc dọn riêng từng Album cá nhân và Smart Album (*Yêu thích*, *Selfie*, *Live Photos*, *Chụp liên tiếp*, *Toàn cảnh*, *Quay chậm*, *Tua nhanh*).

### Màn hình Quẹt 120Hz (`SwipeDeckView`)
- **Con trỏ O(1) & Vật lý chồng 3 thẻ chuẩn Tinder:** Chồng thẻ nổi lên theo thời gian thực 120Hz (`0.03 ms` mỗi cú quẹt ngay cả với 100.000 mục), bàn giao thẻ mượt tuyệt đối không giựt (`withTransaction` + `@GestureState`), dấu đóng **XÓA / GIỮ / YÊU THÍCH**, phản hồi rung Haptic và cụm 4 nút Liquid Glass (`Undo`, `Xóa`, `Yêu thích`, `Giữ`) phản hồi tức thì.
- **Hoàn tác 100 bước xuyên qua Compact:** Đưa thẻ quay lại đỉnh chồng đúng thứ tự LIFO và khôi phục chính xác trạng thái `isFavorite` trong ứng dụng Ảnh.
- **So sánh 2 tấm song song (`CompareSheetView`):** So sánh trực tiếp 2 ảnh liền kề kèm tự chấm độ nét (gắn nhãn **Nét hơn**), chuyển bố cục trên-dưới ↔ trái-phải và 4 nút quyết định đồng bộ chiều cao 46pt.
- **Nhấn giữ phát Live Photo (`CardLivePhotoView`):** Nhấn giữ trực tiếp trên thẻ Live Photo để xem chuyển động qua `PHLivePhotoView`; chạm nút phóng to góc trên để soi nét 5× (`ZoomPreviewSheet`).
- **Tự phát video tắt tiếng (`CardVideoView`):** Giữ duy nhất 1 `AVPlayer` nhẹ lặp lại trên thẻ trên cùng kèm nút kính mờ bật/tắt tiếng nhạy tức thì.

### Giỏ chờ xóa an toàn (`TrashBasketView`)
- **Gom trước, xóa sau:** Quẹt trái chỉ đưa ảnh vào Giỏ chờ xóa chứ chưa đụng vào dữ liệu thật trong Ảnh.
- **Lưới 3 cột kiểm tra lại:** Chạm từng ảnh để phóng to xem kỹ, khôi phục nhanh từng tấm 1 chạm hoặc bấm **Khôi phục hết** qua hộp thoại xác nhận căn giữa.
- **Xóa hàng loạt trong 1 hộp thoại iOS duy nhất:** Gọi 1 lệnh batch `PHPhotoLibrary.shared().performChanges` để iOS chỉ hỏi xác nhận 1 lần cho cả đợt (ảnh vẫn còn **30 ngày** trong mục *Đã xóa gần đây* của iPhone), kèm âm thanh Lo-Fi Rhodes êm dịu (`AVAudioSession .ambient`).

### Thống kê & Cài đặt riêng biệt (`StatsView` & `SettingsView`)
- **Thống kê ngoại tuyến:** Tổng dung lượng đã giải phóng (chỉ cộng sau khi iOS xác nhận xóa thật), tổng số ảnh đã xóa/đã giữ, chuỗi ngày dọn ảnh, biểu đồ **Swift Charts 7 ngày** kèm mục tiêu hằng ngày, **Phân tích thư viện** (Ảnh chụp / Video / Screenshots / Yêu thích) và **Kỷ lục & Nhịp dọn**.
- **Sheet Cài đặt gọn gàng:** Mở từ nút bánh răng góc trên phải tab Thống kê — chỉnh mục tiêu mỗi ngày (`10 / 20 / 50`), chuyển ngôn ngữ trực tiếp **Tiếng Việt / English / Theo hệ thống**, bật/tắt tự phát video, rung Haptic, âm thanh hiệu ứng, kiểm tra quyền Ảnh và đặt lại lịch sử *Đã duyệt*.

## Tương thích & Yêu cầu

| Yêu cầu | Chi tiết |
|---|---|
| **Hệ điều hành hỗ trợ** | iOS 26.0+ (iPhone và iPad, `TARGETED_DEVICE_FAMILY: "1,2"`) |
| **Bundle ID & Target** | `com.phohoccode.iswipeclean` — **1 target ứng dụng iOS = 1 App ID** (không kèm Extension) |
| **Công cụ biên dịch** | Xcode 26 (runner `macos-15-intel` trên GitHub Actions với `Xcode_26*.app`) + [XcodeGen](https://github.com/yonaskolb/XcodeGen) |
| **Thư viện bên thứ ba** | Không — 100% framework gốc Apple (`SwiftUI`, `Photos`, `PhotosUI`, `AVFoundation`, `Vision`, `Charts`, `libsqlite3`) |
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

ISwipeClean giữ gọn đúng **1 target iOS (1 App ID)** viết theo chuẩn **Swift 6** strict concurrency, sử dụng cơ sở dữ liệu **SQLite + WAL** (`SQLiteDatabase`) và lập chỉ mục O(1) để chạy mượt 120Hz trên thư viện 100.000+ ảnh & video.

```mermaid
flowchart TD
    subgraph UI["Giao diện SwiftUI Liquid Glass (iOS 26+)"]
        Browse["BrowseView & SimilarPhotosView"]
        Swipe["SwipeDeckView, MediaCardView, CompareSheetView"]
        Trash["TrashBasketView & ZoomPreviewSheet"]
        Stats["StatsView & SettingsView"]
    end

    subgraph State["@MainActor Observable ViewModels"]
        LibVM["LibraryViewModel (Bộ đếm O(1) + Chống Race Condition)"]
        DeckVM["SwipeDeckViewModel (Con trỏ O(1) + Compact Deck)"]
        L10n["AppLocalization (vi / en)"]
    end

    subgraph Services["Dịch vụ & Background Actors (Swift 6)"]
        PhotoSvc["PhotoLibraryService (Incremental PHChange + LRU)"]
        MediaSvc["MediaLoaderService (PHCachingImageManager + LivePhoto + AVPlayer)"]
        SizeCache["AssetSizeCache actor (SQLite WAL + Giới hạn XPC)"]
        SmartSvc["SmartAnalysisService actor (Vision + Checkpoint + Thermal Guard)"]
        Store["LocalStore actor (Ghi Delta SQLite WAL)"]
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

## Giới hạn đã biết

- **Giới hạn ký bằng Apple ID miễn phí:** Chứng chỉ có hạn **7 ngày** và cần gia hạn lại qua Sideloadly (chỉ tốn 1 slot App ID).
- **Ảnh iCloud (*Tối ưu dung lượng iPhone*):** ISwipeClean không gửi bất kỳ yêu cầu mạng bên thứ ba nào; tuy nhiên PhotoKit của hệ thống (`isNetworkAccessAllowed = true`) có thể tải bản xem trước/video từ iCloud khi bạn xem ảnh chỉ lưu trên đám mây. Riêng bộ quét Vision chỉ đọc thumbnail có sẵn trên máy (`isNetworkAccessAllowed = false`) để quét nhanh và ngoại tuyến hoàn toàn.
- **Phạm vi kiểm thử tự động CI:** GitHub Actions chạy bộ Release Gate `ISwipeCleanTests` (SQLite WAL, migration, crash recovery, cache invalidation, chống race condition, thermal guard và benchmark `-O` quy mô 10k/50k/100k) trên macOS native, đồng thời xác minh biên dịch Release `iphoneos` Swift 6 trên Xcode 26 SDK và đóng gói `.ipa`.

## Giấy phép

**Repository hiện chưa có tệp giấy phép (`LICENSE`).** Cho đến khi chủ sở hữu dự án bổ sung giấy phép chính thức, mọi quyền vẫn thuộc về chủ sở hữu mã nguồn và dự án chưa được cấp phép mã nguồn mở để phân phối lại hoặc sử dụng thương mại.
