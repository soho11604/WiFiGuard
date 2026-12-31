# WiFiGuard — Tweak Ổn định Wi-Fi & Ẩn danh Mạng LAN cho iOS 15–16 Dopamine RootHide

Tweak Theos tối ưu riêng cho **iOS 15–16 Dopamine RootHide** (`THEOS_PACKAGE_SCHEME=roothide`, `iphoneos-arm64e`, dùng chuẩn `<roothide.h>` + `jbroot()`), đồng thời tương thích ngược với Dopamine rootless thường.

## Thiết kế An toàn & Giữ nguyên khả năng ẩn Jailbreak của RootHide
- **KHÔNG** đụng `nvram wifiaddr` hay `ifconfig en0 ether` (tránh bootloop / mất kích hoạt).
- **KHÔNG** inject vào `wifid`, `configd`, hay bất kỳ ứng dụng ngân hàng/game nào (chỉ inject vào `SpringBoard` và `Preferences`) — giữ trọn lợi thế ẩn jailbreak của **Dopamine RootHide**.
- **Đủ quyền chuẩn RootHide** cho công cụ dòng lệnh `wifiguard-ctl` (`platform-application`, `no-sandbox`, `AppBundles`, `AppDataContainers`, `SCPreferences-write-access`) và lưu dữ liệu sao lưu bên trong `jbroot(/var/...)`.

## Tính năng

1. **Giữ Wi-Fi sống khi khóa màn hình (`Keep-Alive`):** Dùng `MobileWiFi.framework` (nạp động `dlopen`) giữ Wi-Fi liên tục khi tắt màn hình, hết cảnh trễ/rớt kết nối mỗi lần mở máy.
2. **Gỡ giới hạn sóng yếu `-80 dBm` (`WFScanRequest`):** Hiển thị và cho phép kết nối các điểm phát Wi-Fi yếu ở xa mà iOS mặc định ẩn đi.
3. **Ẩn danh tên máy trong mạng LAN (`wifiguard-ctl`):** Đổi `LocalHostName` & `ComputerName` qua `SCPreferences` sang mã trung tính (`device-XXXX`), che tên thật trên bảng DHCP router (Option 12) và mDNS `.local` (tự sao lưu tên gốc vào `jbroot` để khôi phục bất kỳ lúc nào).
4. **Chế độ yên tĩnh `AWDL` (`wifiguard-ctl quiet-awdl`):** Tắt tạm `awdl0` giảm các đợt nhảy ping 100–300 ms và hạn chế phát hiện P2P xung quanh (tự bật lại sau khi khởi động lại máy).
5. **DNS Mã hóa toàn hệ thống (`profiles/WiFiGuard-Cloudflare-DoH.mobileconfig`):** Hồ sơ Cloudflare DoH `1.1.1.1` chuẩn Apple — chống lộ tên miền truy cập trong LAN, không dùng khe VPN.

## Cách build file `.deb` RootHide không cần Mac (GitHub Actions)

1. Tạo một repository mới trên GitHub và đẩy toàn bộ thư mục `WiFiGuard` này lên nhánh `main`.
2. Mở tab **Actions → Build WiFiGuard (.deb)** → bấm **Run workflow** (hoặc chờ tự chạy khi push).
3. Tải artifact **`WiFiGuard-debs`** → lấy file **`WiFiGuard-1.0.0-roothide.deb`** (chuẩn `iphoneos-arm64e`, cài thẳng vào Sileo/Zebra trên Dopamine RootHide mà **không cần chuyển đổi qua RootHide Patcher**).

## Cài đặt & Sử dụng trên iPhone (Dopamine RootHide)

1. Cài **`WiFiGuard-1.0.0-roothide.deb`** qua **Sileo** hoặc **Zebra** → Respring.
2. Vào **Cài đặt → WiFiGuard** bật giữ sóng khi khóa màn hình và gỡ giới hạn `-80 dBm`.
3. Vào **Cài đặt → Wi-Fi → `(i)`** ở từng mạng Wi-Fi → bật **Địa chỉ Wi-Fi Riêng tư (Private Wi-Fi Address)**.
4. Mở **NewTerm** (hoặc SSH vào máy) chạy lệnh ẩn danh LAN:
   ```bash
   wifiguard-ctl status
   sudo wifiguard-ctl anonymize
   sudo wifiguard-ctl quiet-awdl
   ```
   *(Khôi phục tên máy gốc bất cứ lúc nào: `sudo wifiguard-ctl restore`)*
5. Cài file `profiles/WiFiGuard-Cloudflare-DoH.mobileconfig` trên iPhone (**Cài đặt → Đã tải về hồ sơ**) để mã hóa toàn bộ truy vấn DNS.
