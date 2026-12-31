# WiFiGuard v1.1.0 — Tweak Ổn định Wi-Fi & Ẩn danh Mạng LAN Tự động (iOS 15–16 Dopamine RootHide)

Bản **v1.1.0** đã tích hợp sẵn **tự động ẩn danh tên máy LAN (`anonymize`) và tắt tạm `awdl0` (`quiet-awdl`) ngay bên trong file `.deb`** (kèm dịch vụ nền siêu nhẹ và nút bật/tắt trong **Cài đặt → WiFiGuard** — **không cần gõ lệnh Terminal/SSH**).

## Điểm mới ở v1.1.0
- **Cài xong chạy ngay (`postinst`):** Ngay khi bạn cài `.deb` trong Sileo/Zebra, `WiFiGuard` tự sao lưu tên máy gốc, đổi tên LAN sang dạng trung tính `device-XXXX` (chặn lộ tên thật trên DHCP router & mDNS `.local`) và tắt tạm `awdl0`.
- **Điều khiển hoàn toàn trong Cài đặt → WiFiGuard:**
  - Công tắc **Ẩn danh tên máy LAN (DHCP + mDNS)** — tắt đi sẽ tự khôi phục tên gốc!
  - Công tắc **Tắt tạm AWDL (Giảm lag & ẩn P2P)** — tắt đi là dùng lại AirDrop ngay lập tức!
  - Nút **Đổi tên LAN ngẫu nhiên mới** — 1 chạm tạo mã `device-XXXX` mới.
- **Tự động dọn sạch khi gỡ cài đặt (`prerm`):** Khi gỡ `WiFiGuard` trong Sileo, tên máy gốc và `awdl0` tự động được khôi phục về nguyên bản.
- **An toàn & giữ nguyên khả năng ẩn Jailbreak của RootHide:** Không đụng NVRAM, không inject vào `wifid`, `configd` hay bất kỳ ứng dụng ngân hàng/game nào.

## Cài đặt & Sử dụng
1. Build trên GitHub Actions → tải **`WiFiGuard-1.1.0-roothide.deb`** (cho Dopamine RootHide) hoặc **`WiFiGuard-1.1.0-rootless.deb`** (cho Dopamine rootless thường).
2. Cài file `.deb` qua **Sileo / Zebra** → **Respring** → **Tắt rồi bật lại Wi-Fi** trên iPhone (để router cập nhật tên `device-XXXX` mới).
3. Kiểm tra **Cài đặt → Wi-Fi → `(i)`** đảm bảo đã bật **Địa chỉ Wi-Fi Riêng tư**.
4. Cài thêm hồ sơ **`profiles/WiFiGuard-Cloudflare-DoH.mobileconfig`** để mã hóa toàn bộ truy vấn DNS trong LAN.
