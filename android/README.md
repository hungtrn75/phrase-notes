# PhraseNotes cho Android

Ứng dụng Kotlin và Jetpack Compose. Mở thư mục này như một dự án độc lập trong Android Studio. Dự án dùng JDK 17, Gradle 8.11.1 trở lên trong dòng 8.x, Android SDK 36 và hỗ trợ thiết bị từ API 26.

## Kết nối dữ liệu của bản web

1. Trong Firebase project đang dùng cho web, đăng ký ứng dụng Android với package name **com.phrasenotes.android**. Thêm SHA-1 của chứng thư ký dùng cho ứng dụng, bật Google trong Firebase Authentication và tải lại cấu hình Firebase sau khi bật Google.
2. Đặt **google-services.json** tại **app/google-services.json**. Cấu hình cần có OAuth client loại Web để Google Services tạo **default_web_client_id**. [Hướng dẫn Firebase cho đăng nhập Google trên Android](https://firebase.google.com/docs/auth/android/google-signin).
3. Đặt **phraseNotesApiOrigin** trong Gradle user properties, ví dụ cấu hình bên dưới. Dùng origin HTTPS của Firebase Hosting đã định tuyến **/api/** tới Cloud Function của repo. Backend cần xác thực token từ cùng Firebase project.

   ~~~properties
   phraseNotesApiOrigin=https://YOUR_PROJECT.web.app
   ~~~

4. Dùng Firestore Rules và Storage Rules ở thư mục gốc của repo. Đăng nhập cùng tài khoản để mở tài liệu và bài shadowing đã lưu trên web.
5. Trong **Cài đặt**, thêm và chọn Gemini API key để dùng các tính năng Gemini. API key, trình độ, thư viện cụm và tiến độ ôn được lưu riêng trên thiết bị Android. Android nhập được tài liệu JSON đã xuất từ web, kể cả tài liệu cũ từng lưu trong IndexedDB.

## Sử dụng

- Nhấn giữ trong văn bản gốc để chọn cụm, hoặc dùng **Tìm và chọn cụm**. Khi lưu, tài liệu dùng cùng định dạng JSON và cơ chế revision với web.
- Chạm flashcard để lật thẻ, rồi chọn **Ôn lại** hoặc **Đã nhớ**.
- Từ **Ôn cụm từ**, thêm các cụm theo dòng hoặc đưa vùng tô từ tài liệu vào thư viện. Có bài ôn đến hạn, bài luyện tự chọn và ôn theo lỗi lặp.
- Mở **Luyện shadowing** từ tài liệu để tạo bài hoặc mở bài đã lưu. Có audio toàn bài và từng câu, tốc độ, lặp, IPA, chỉnh mốc, ghi âm và nghe chép.

Các thiết lập Android ở trên thuộc bước tích hợp theo môi trường sử dụng. Phiên này chỉ thêm mã nguồn và kiểm tra tĩnh, chưa build hay chạy ứng dụng.
