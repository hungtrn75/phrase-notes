import SwiftUI

struct SignInView: View {
    let session: Session
    @ScaledMetric(relativeTo: .largeTitle) private var wordmarkSize = 52

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    Label("PhraseNotes", systemImage: "highlighter")
                        .font(.headline.bold())
                        .foregroundStyle(StudyTheme.accent)

                    signInArtwork

                    VStack(alignment: .leading, spacing: 10) {
                        Text("Ghi chú hôm nay.\nNhớ lâu hơn.")
                            .font(.system(size: wordmarkSize, weight: .regular, design: .serif))
                            .tracking(-1.4)
                            .accessibilityAddTraits(.isHeader)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("Lưu cụm từ khi đọc và ôn lại từ chính những câu bạn gặp.")
                            .font(.body)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if let error = session.configurationError {
                        Label(error, systemImage: "exclamationmark.circle").modifier(StudyCard())
                    } else if session.configured {
                        Button {
                            Task { await session.signIn() }
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "person.crop.circle")
                                Text(session.signingIn ? "Đang đăng nhập…" : "Đăng nhập bằng Google")
                                Spacer(minLength: 8)
                                if session.signingIn { ProgressView().tint(.white) }
                                else { Image(systemName: "arrow.right") }
                            }
                            .padding(.vertical, 4)
                        }
                        .buttonStyle(StudyButton())
                        .disabled(session.signingIn)
                    }
                    if let error = session.error {
                        Text(error).font(.footnote).foregroundStyle(.red)
                    }
                }
                .padding(26)
                .frame(maxWidth: 500, minHeight: proxy.size.height, alignment: .center)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background(StudyTheme.background.ignoresSafeArea())
    }

    private var signInArtwork: some View {
        ZStack {
            StudyTheme.hero
            HeroLines().stroke(StudyTheme.lime.opacity(0.24), lineWidth: 1)
                .frame(width: 200, height: 150)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            RoundedRectangle(cornerRadius: 16)
                .fill(StudyTheme.lime)
                .frame(width: 190, height: 112)
                .rotationEffect(.degrees(9))
                .offset(x: 16, y: 10)
            VStack(alignment: .leading, spacing: 10) {
                Image(systemName: "quote.opening").font(.headline).foregroundStyle(StudyTheme.moss)
                Text("make it stick")
                    .font(.system(.title2, design: .serif).italic())
                    .fixedSize()
                    .foregroundStyle(StudyTheme.forest)
                Capsule()
                    .fill(StudyTheme.lime)
                    .frame(width: 117, height: 5)
            }
            .padding(15)
            .frame(width: 190, height: 112, alignment: .leading)
            .background(Color(red: 0.99, green: 0.98, blue: 0.93), in: .rect(cornerRadius: 16))
            .rotationEffect(.degrees(-7))
            .offset(x: -10, y: -8)
        }
        .frame(height: 196)
        .clipShape(.rect(cornerRadius: 26))
        .accessibilityHidden(true)
    }
}
