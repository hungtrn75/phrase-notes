# Phrase Notes

Ứng dụng ghi chú Anh–Việt chạy trên trình duyệt, lưu tài liệu trong IndexedDB của máy.

- [Android](android/README.md) dùng Kotlin và Jetpack Compose.
- [iOS](ios/README.md) dùng Swift và SwiftUI.

## Chạy local

Dùng Node.js 20 trở lên cho bản web.

```sh
npm ci
npm run dev
```

Mở http://127.0.0.1:5173. Dùng cùng địa chỉ và trình duyệt để mở lại tài liệu; dữ liệu của `localhost` và `127.0.0.1` là hai vùng lưu trữ riêng. Sau khi cài dependencies, ứng dụng không cần tài nguyên mạng. Dùng Xuất JSON để sao lưu.

`npm run build` kiểm tra TypeScript và tạo bản build; `npm test` chạy kiểm thử.

Giao diện web dùng Tailwind CSS 4 qua Vite. Cấu hình nằm trong `src/tailwind.css`, với Preflight tắt. Các kiểu dùng chung và selector cho trạng thái tương tác được tổ hợp bằng `@apply` trong `src/tailwind/`.

## Phạm vi hiện tại

Hỗ trợ tạo tài liệu, chọn và tô cụm từ, tối đa ba ghi chú theo vị trí, tìm cụm bằng bàn phím, dịch, lưu tự động, xử lý xung đột và nhập/xuất JSON. Ghi chú ngắn được đặt gần cụm từ; khi không đủ chỗ, nội dung đầy đủ vẫn có trong bảng bên. Việc xếp nhãn nâng cao, sửa nguồn trước vùng tô đầu tiên và kiểm thử trình duyệt/cảm ứng chưa hoàn tất.

## Đánh giá bằng Gemini

Tạo API key Gemini, đặt `GEMINI_API_KEY` trong môi trường máy chủ (hoặc tệp `.env.local` không được chia sẻ), sau đó chạy lại `npm run dev`. Chọn **Đánh giá với Gemini** trong tài liệu để gửi văn bản gốc và các cụm đã tô cùng ghi chú đến Google. Kết quả được lưu cùng tài liệu; cụm chưa có nghĩa nhận gợi ý. Gemini có thể sai, nên hãy kiểm tra lại nhận xét. Trên Site, cấu hình `GEMINI_API_KEY` như một secret trên hosting trước khi triển khai. Tính năng cần kết nối Internet và có thể phát sinh phí API.

## Thiết lập Firebase

1. Tạo một Firebase project, đăng ký ứng dụng Web và tạo Cloud Firestore.
2. Bật Google trong Authentication → Sign-in method; thêm tên miền chạy ứng dụng vào Authentication → Settings → Authorized domains.
3. Sao chép `.env.example` thành `.env.local` và điền bốn giá trị `VITE_FIREBASE_*` từ cấu hình Firebase Web. Không đưa service account hoặc private key vào ứng dụng.
4. Áp dụng nội dung `firestore.rules` trong Firestore → Rules trước khi sử dụng. Mỗi tài khoản chỉ được đọc và ghi tài liệu của chính mình.
5. Chạy `npm install` và `npm run dev`, đăng nhập bằng Google. Ở thư viện, chọn **Chuyển tài liệu từ trình duyệt này** để sao chép dữ liệu IndexedDB cũ lên tài khoản; dữ liệu gốc không bị xóa. Dữ liệu trên origin khác cần được xuất JSON rồi nhập lại.

Firestore cần kết nối mạng để lưu transaction. Chưa tự động chuyển dữ liệu từ Site thử nghiệm hoặc từ trình duyệt/origin khác.

Thư viện **Ôn cụm từ** và tiến độ ôn đồng bộ theo tài khoản trên web và iOS. Để chuyển dữ liệu cũ, mở bản mới trên đúng địa chỉ web và trình duyệt đã lưu cụm từ hoặc trên iPhone đã có dữ liệu, rồi đăng nhập như trước. Ứng dụng tự gộp dữ liệu cũ vào thư viện Firestore của tài khoản và giữ bản gốc trên thiết bị.

## Shadowing

Mở tài liệu rồi chọn **Luyện shadowing** để tạo bài luyện từ chính các câu tiếng Anh trong tài liệu; Gemini dịch từng câu sang tiếng Việt. Bài được lưu trong Firestore theo tài liệu và tài khoản. Mở bài để nghe từng câu hoặc lần lượt, thay đổi tốc độ/giọng, ẩn nghĩa và tự ghi âm. Giọng mẫu dùng giọng tổng hợp trên thiết bị; bản ghi âm nằm trong phiên, không được đồng bộ. Micro cần HTTPS hoặc localhost.

Trong **Cài đặt Gemini**, người dùng có thể lưu nhiều API key, đặt tên và chọn key đang dùng. Nếu gọi lỗi, chọn key khác và thử lại; ứng dụng không tự động thử lại. Các key được lưu trong trình duyệt trên thiết bị của mình. Key không đồng bộ giữa các thiết bị và có thể được đọc bởi người có quyền truy cập trình duyệt; chỉ dùng thiết bị tin cậy. Khi gửi yêu cầu, key đi qua máy chủ ứng dụng tới Gemini. Trước khi dùng bài shadowing, cập nhật Firestore Rules theo `firestore.rules` để cho phép tài khoản truy cập bộ sưu tập shadowing của chính mình. Cần chạy máy chủ ứng dụng cho `/api/shadowing`; bản static preview Vite không cung cấp API này. Hosting cần HTTPS và có endpoint Worker tương ứng.

### Audio Gemini cho Shadowing

Thêm `VITE_FIREBASE_STORAGE_BUCKET` vào `.env.local` hoặc `.env` bằng tên bucket trong Firebase Console, bật Cloud Storage for Firebase, và áp dụng `storage.rules` cùng `firestore.rules` trước khi tạo bài. Khởi động lại server sau khi đổi cấu hình. Gemini tạo một file WAV cho toàn bộ tài liệu bằng model TTS và giọng Orus (có hướng dẫn phát âm Mỹ); file được lưu ở Storage của tài khoản. Mốc đầu/cuối câu được ước lượng theo độ dài văn bản và khoảng lặng, có thể chỉnh thủ công khi luyện. Mỗi tài liệu hỗ trợ tối đa 6.000 ký tự khi tạo audio. Nội dung tạo sinh có thể khác biệt về giọng và phát âm. Việc gọi Gemini TTS và sử dụng Storage có thể phát sinh chi phí hoặc cần gói thanh toán phù hợp. Bài cũ dùng giọng thiết bị cần tạo lại để có audio Gemini. API key và nội dung được gửi tới Google khi tạo bài.

## Nghe chép chính tả từ YouTube

Sau khi đăng nhập, mở **Nghe chép**, dán link video rồi chọn **Tạo bài từ link**. Máy chủ lấy audio gốc và phụ đề tiếng Anh của video công khai dài tối đa 5 phút. Khi lưu xong, ứng dụng mở bài để luyện. Nếu video thiếu phụ đề hoặc máy chủ không truy cập được YouTube, có thể chọn **Nhập tệp thủ công**. Tệp JSON nhập tay có mảng `segments`, mỗi phần tử có `text`, `startMs` và `endMs` tính bằng mili giây từ đầu tệp audio. Ví dụ `{ "text": "See you tomorrow.", "startMs": 2000, "endMs": 3200 }`.

Bài nghe và tiến độ được lưu riêng theo tài khoản trong Firestore. Tệp audio được lưu trong Firebase Storage. Cần cấu hình `VITE_FIREBASE_STORAGE_BUCKET` và áp dụng cả `firestore.rules` lẫn `storage.rules` vào đúng dự án Firebase trước khi nhập bài.

Luồng dán link chạy trên Vite dev server hoặc Firebase Functions. Firebase Functions tự cài bản `yt-dlp` đã ghim và kiểm tra SHA-256 khi build. Trên máy phát triển Linux x64, chạy `npm run gcp-build --prefix functions` một lần. Trên macOS hoặc hệ khác, cài `yt-dlp` tương thích trên `PATH` hoặc đặt `YT_DLP_PATH` khi chạy Vite. Máy chủ cần truy cập được YouTube và máy chủ cung cấp audio của video.

### Tiện ích Chrome

1. Chạy `npm ci` và `npm run build:extension` để tạo thư mục `dist-extension`.
2. Mở `chrome://extensions`, bật **Developer mode**, chọn **Load unpacked** rồi chọn thư mục `dist-extension`.
3. Mở video YouTube và bấm **Tạo bài nghe chép** trên trình phát. Phrase Notes mở trong một tab mới với link đã điền sẵn. Bấm **Tạo bài từ link** trên web để xác nhận. Popup của tiện ích cho phép dán link thủ công hoặc đổi địa chỉ web sang tên miền riêng hay localhost.

Tiện ích chỉ chuyển mã video sang web Phrase Notes. Cần triển khai bản web có hỗ trợ nhận link và Firebase Functions tạo bài để dùng trên tên miền chính.

## Firebase Hosting

`firebase.json` cấu hình Hosting phục vụ giao diện và chuyển `/api/**` tới Cloud Function xác thực Firebase ID token trước khi gọi Gemini. Firebase Hosting + Cloud Functions cần gói Blaze; các yêu cầu qua Hosting có giới hạn 60 giây, vì vậy tạo Shadowing hoặc audio dài có thể bị timeout. Cần kiểm thử thực tế bằng Firebase Emulator và tài khoản của bạn trước khi triển khai.

Sau khi cài Firebase CLI, đăng nhập và chọn đúng project, chạy `npm install`, `npm install --prefix functions`, `npm run build`, rồi `firebase deploy --only functions,hosting,firestore:rules`. Cấu hình Firebase Authentication cho domain Hosting và áp dụng Storage Rules trước khi dùng audio. Không đưa `.env` hoặc Gemini key vào source; giá trị `VITE_FIREBASE_*` được nhúng vào bản build trình duyệt. Các key Gemini người dùng tự cài vẫn lưu trong trình duyệt của người đó.
