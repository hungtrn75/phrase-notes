import SwiftUI

struct Flashcard: Identifiable {
    let id: String
    let phrase: String
    let meaning: String
}

enum FlashcardRating {
    case review, remembered

    var direction: CGFloat { self == .review ? -1 : 1 }
    var title: String { self == .review ? "Cần ôn lại" : "Đã nhớ" }
    var symbol: String { self == .review ? "arrow.uturn.backward" : "checkmark" }
    var verdict: Verdict { self == .review ? .retry : .correct }

    static func swipe(translation: CGSize, predicted: CGSize) -> Self? {
        let horizontal = translation.width
        guard abs(horizontal) >= 28, abs(horizontal) > abs(translation.height) * 1.3 else { return nil }
        let projected = predicted.width
        guard abs(horizontal) >= 88 || (abs(projected) >= 125 && horizontal.sign == projected.sign) else { return nil }
        return horizontal < 0 ? .review : .remembered
    }
}

struct FlashcardsView: View {
    var saveRating: ((Flashcard, FlashcardRating) async throws -> Void)?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var drag: CGFloat = 0
    @State private var queue: [Flashcard]
    @State private var again: [Flashcard] = []
    @State private var index = 0
    @State private var flipped = false
    @State private var submitted: FlashcardRating?
    @State private var exitOffset: CGFloat = 0
    @State private var cardWidth: CGFloat = 0
    @State private var error: String?
    @State private var audio = AudioSession()

    init(cards: [Flashcard], saveRating: ((Flashcard, FlashcardRating) async throws -> Void)? = nil) {
        _queue = State(initialValue: cards)
        self.saveRating = saveRating
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    if queue.isEmpty {
                        ContentUnavailableView("Chưa có thẻ", systemImage: "rectangle.on.rectangle",
                                               description: Text("Thêm cụm từ có nghĩa để bắt đầu."))
                    } else if queue.indices.contains(index) {
                        study(queue[index])
                    } else {
                        results
                    }
                }
                .padding(StudyTheme.margin)
                .frame(maxWidth: 600)
                .frame(maxWidth: .infinity)
            }
            .clipShape(Rectangle())
            .background(StudyTheme.background.ignoresSafeArea())
            .navigationTitle("Flashcard")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Đóng") { dismiss() }.disabled(submitted != nil)
                }
            }
            .onDisappear { audio.stop() }
        }
        .interactiveDismissDisabled(submitted != nil)
    }

    private func study(_ card: Flashcard) -> some View {
        VStack(spacing: 12) {
            HStack {
                Text("Thẻ \(index + 1)/\(queue.count)")
                    .font(.subheadline.bold().monospacedDigit())
                ProgressView(value: Double(index + 1), total: Double(queue.count))
                    .padding(.horizontal, 4)
                    .accessibilityHidden(true)
                Button("Nghe cụm từ", systemImage: "speaker.wave.2") { audio.speak(card.phrase) }
                    .labelStyle(.iconOnly)
                    .frame(width: 44, height: 44)
            }
            .foregroundStyle(StudyTheme.accent)

            deckCard(card)
                .id(card.id)

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { ratingButtons(card) }
                VStack(spacing: 8) { ratingButtons(card) }
            }
            .disabled(submitted != nil)
            if let message = error ?? audio.error {
                Text(message).font(.footnote).foregroundStyle(.red)
            }
        }
    }

    private func deckCard(_ card: Flashcard) -> some View {
        let offset = submitted == nil ? drag : exitOffset
        let indicator = submitted ?? (abs(drag) >= 28 ? (drag < 0 ? .review : .remembered) : nil)

        return VStack(spacing: 14) {
            Text(flipped ? "Nghĩa" : "Cụm từ")
                .font(.subheadline.weight(.semibold))
            Text(flipped ? card.meaning : card.phrase)
                .font(.system(.title, design: .serif).bold())
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
            Text(flipped ? "Chạm để xem cụm từ" : "Chạm để xem nghĩa")
                .font(.footnote)
        }
        .padding(22)
        .frame(minHeight: 260)
        .foregroundStyle(flipped ? StudyTheme.forest : .white)
        .background {
            if flipped { StudyTheme.lime } else { StudyTheme.hero }
        }
        .clipShape(.rect(cornerRadius: 25))
        .overlay(alignment: .top) {
            if let indicator {
                Label(indicator.title, systemImage: indicator.symbol)
                    .font(.subheadline.bold())
                    .foregroundStyle(StudyTheme.forest)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(StudyTheme.lime, in: .capsule)
                    .padding(8)
                    .accessibilityHidden(true)
            }
        }
        .opacity(reduceMotion && exitOffset != 0 ? 0 : 1)
        .offset(x: reduceMotion ? 0 : offset)
        .rotationEffect(.degrees(reduceMotion ? 0 : Double(max(-12, min(12, offset / 18)))))
        .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { cardWidth = $0 }
        .contentShape(.rect(cornerRadius: 25))
        .onTapGesture { flip() }
        .simultaneousGesture(swipe(card))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(flipped ? card.meaning : card.phrase)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(flipped ? "Lật để xem cụm từ" : "Lật để xem nghĩa")
        .accessibilityAction { flip() }
        .accessibilityAction(named: Text(FlashcardRating.review.title)) { rate(card, as: .review) }
        .accessibilityAction(named: Text(FlashcardRating.remembered.title)) { rate(card, as: .remembered) }
    }

    private func swipe(_ card: Flashcard) -> some Gesture {
        DragGesture(minimumDistance: 12)
            .updating($drag) { value, state, _ in
                guard submitted == nil else { return }
                let movement = value.translation
                state = abs(movement.width) > abs(movement.height) * 1.3 ? movement.width : 0
            }
            .onEnded { value in
                guard let rating = FlashcardRating.swipe(translation: value.translation,
                                                         predicted: value.predictedEndTranslation) else { return }
                rate(card, as: rating, from: value.translation.width)
            }
    }

    @ViewBuilder private func ratingButtons(_ card: Flashcard) -> some View {
        Button { rate(card, as: .review) } label: {
            Label("Cần ôn lại", systemImage: "arrow.left").frame(maxWidth: .infinity)
        }
        .buttonStyle(StudyButton(kind: .secondary))
        .accessibilityHint("Bạn cũng có thể vuốt thẻ sang trái")
        Button { rate(card, as: .remembered) } label: {
            Label("Đã nhớ", systemImage: "arrow.right").frame(maxWidth: .infinity)
        }
        .buttonStyle(StudyButton())
        .accessibilityHint("Bạn cũng có thể vuốt thẻ sang phải")
    }

    private var results: some View {
        StudyHero(title: "Hoàn thành lượt ôn",
                  subtitle: "Đã nhớ \(queue.count - again.count) · Cần ôn lại \(again.count)",
                  icon: "checkmark.circle") {
            if !again.isEmpty {
                Button("Ôn các thẻ chưa nhớ", systemImage: "arrow.counterclockwise") {
                    queue = again
                    again = []
                    index = 0
                }
                .buttonStyle(StudyButton(kind: .bright))
            }
        }
    }

    private func flip() {
        guard submitted == nil, drag == 0 else { return }
        flipped.toggle()
    }

    private func rate(_ card: Flashcard, as rating: FlashcardRating, from offset: CGFloat = 0) {
        guard submitted == nil, queue.indices.contains(index), queue[index].id == card.id else { return }
        submitted = rating
        exitOffset = reduceMotion ? 0 : offset
        error = nil
        audio.stop()

        Task {
            do {
                try await saveRating?(card, rating)
            } catch {
                self.error = error.localizedDescription
                exitOffset = 0
                submitted = nil
                return
            }
            withAnimation(.easeOut(duration: reduceMotion ? 0.12 : 0.22)) {
                exitOffset = rating.direction * (max(cardWidth, 320) + 80)
            } completion: {
                if rating == .review { again.append(card) }
                index += 1
                flipped = false
                exitOffset = 0
                submitted = nil
            }
        }
    }
}
