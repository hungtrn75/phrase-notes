# PhraseNotes cho iOS

Mở **PhraseNotes.xcodeproj** trong Xcode. Ứng dụng dùng Swift, SwiftUI và hỗ trợ iPhone, iPad từ iOS/iPadOS 17. Xcode tải Firebase và Google Sign-In qua Swift Package Manager.

## Chạy Debug trên iPhone cá nhân

Có thể dùng Apple Account miễn phí để ký và chạy trực tiếp từ Xcode. Personal Team cấp provisioning profile có hiệu lực 7 ngày. Sau đó, chạy lại từ Xcode để gia hạn. TestFlight và phân phối qua App Store cần tham gia Apple Developer Program. [Apple Developer Account](https://developer.apple.com/help/account/basics/about-your-developer-account)

1. Thêm Apple Account tại **Xcode → Settings → Accounts**.
2. Vào target **PhraseNotes → Signing & Capabilities**, bật **Automatically manage signing** và chọn **Personal Team** hoặc team hiện có. Nếu Bundle Identifier đã được dùng, đổi **PHRASE_NOTES_BUNDLE_ID** trong **Local.xcconfig** sang một identifier riêng và dùng đúng giá trị đó khi đăng ký app iOS trong Firebase.
3. Kết nối và tin cậy máy Mac trên iPhone. Bật **Developer Mode** trong **Settings → Privacy & Security** nếu Xcode yêu cầu. Chọn iPhone làm Run Destination rồi bấm **Run**. [Chạy trên thiết bị thật trong Xcode](https://developer.apple.com/documentation/xcode/running-your-app-on-simulated-or-physical-devices) · [Bật Developer Mode](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device)

Nếu máy đã cài app nhưng từ chối mở vì chưa tin cậy người ký, vào **Settings → General → VPN & Device Management**, chọn developer profile của Apple Account trong Xcode và làm theo yêu cầu xác nhận trên iPhone.

## Kết nối tài khoản và dữ liệu với web

1. Trong Firebase project đang dùng cho web, bật Google trong Authentication và đăng ký một app iOS với cùng Bundle Identifier mà Xcode dùng. Mặc định là **com.phrasenotes.ios**.
2. Tải cấu hình vừa được Firebase tạo, lưu thành **FirebaseConfig/GoogleService-Info.plist**. Xcode đưa thư mục **FirebaseConfig** vào bundle ứng dụng. [Hướng dẫn Google Sign-In của Firebase](https://firebase.google.com/docs/auth/ios/google-signin/)
3. Sao chép **Local.xcconfig.example** thành **Local.xcconfig**. Điền **GOOGLE_REVERSED_CLIENT_ID** bằng giá trị **REVERSED_CLIENT_ID** trong plist để ứng dụng nhận được callback đăng nhập. Nếu dùng domain API riêng, đặt **PHRASE_NOTES_API_HOST** thành hostname, ví dụ **study.example.com**. Mặc định app gọi **https://PROJECT_ID.web.app/api/**.
4. Backend cần dùng cùng Firebase project để xác thực ID token. Dùng Firebase Hosting rewrites, Cloud Function và Firestore/Storage Rules ở thư mục gốc của repo. Sau khi đăng nhập cùng tài khoản, bạn có thể mở tài liệu và bài shadowing từ web hoặc Android.
5. Thư viện cụm và tiến độ ôn đồng bộ với bản web qua Firestore. Bản mới tự nhập dữ liệu ôn cũ từ iPhone vào đúng tài khoản. Để chuyển dữ liệu từ web, mở lại đúng địa chỉ web và trình duyệt đã lưu dữ liệu, rồi đăng nhập cùng tài khoản.
6. Vào **Cài đặt** để thêm và chọn Gemini API key. Key lưu trong Keychain. Tài liệu cũ đã xuất JSON từ web có thể nhập trong thư viện iOS.

## Sử dụng

- Nhấn giữ hoặc tìm cụm từ trong tài liệu để tô màu và ghi chú. Có bản dịch, lọc ghi chú, đánh giá với Gemini, nhập/xuất JSON và tự lưu theo revision.
- Chạm thẻ để lật, sau đó chọn **Ôn lại** hoặc **Đã nhớ**.
- **Ôn cụm từ** có lịch ôn đến hạn, tự nhớ, dịch, nói theo hai lượt và luyện những lỗi lặp.
- **Shadowing** dịch câu, tạo audio Gemini, hiển thị IPA và phân tích phát âm. Có phát từng câu hoặc toàn bài, tốc độ, lặp, chỉnh mốc, ghi âm và nghe chép.

Cấu hình Firebase và Apple Account được thiết lập trên máy dùng để chạy.
