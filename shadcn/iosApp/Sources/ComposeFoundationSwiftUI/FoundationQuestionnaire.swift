import SwiftUI

public struct Questionnaire: View {
    public enum Kind {
        case single([Choice<String>])
        case multiple([Choice<String>])
        case text(placeholder: String)
    }

    public enum Answer: Equatable {
        case single(String), multiple(Set<String>), text(String), skipped
    }

    public struct Question: Identifiable {
        public let id: String
        public let title: String
        public let description: String?
        public let kind: Kind
        public let isRequired: Bool
        fileprivate let alternativeInput: (label: String, placeholder: String)?

        public init(id: String, title: String, description: String? = nil, kind: Kind, isRequired: Bool = true) {
            self.init(id: id, title: title, description: description, kind: kind,
                      isRequired: isRequired, alternativeInput: nil)
        }

        /// Allows one named choice or a freeform answer, reported as `Answer.text`.
        public init(
            id: String,
            title: String,
            description: String? = nil,
            choices: [Choice<String>],
            alternativeInputLabel: String,
            alternativeInputPlaceholder: String,
            isRequired: Bool = true
        ) {
            self.init(id: id, title: title, description: description, kind: .single(choices),
                      isRequired: isRequired, alternativeInput: (alternativeInputLabel, alternativeInputPlaceholder))
        }

        private init(
            id: String, title: String, description: String?, kind: Kind, isRequired: Bool,
            alternativeInput: (label: String, placeholder: String)?
        ) {
            self.id = id
            self.title = title
            self.description = description
            self.kind = kind
            self.isRequired = isRequired
            self.alternativeInput = alternativeInput
        }
    }

    @Environment(\.shadcnTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @Binding private var answers: [String: Answer]
    @Binding private var index: Int
    @State private var invalidQuestion: String?
    @State private var alternativeDrafts: [String: String] = [:]
    @State private var attemptedAlternativeValidation: Set<String> = []
    @State private var observedAnswers: [String: Answer] = [:]
    @State private var requestedIndex: Int?

    private let questions: [Question]
    private let onSubmit: ([String: Answer]) -> Void

    public init(
        _ questions: [Question],
        index: Binding<Int>,
        answers: Binding<[String: Answer]>,
        onSubmit: @escaping ([String: Answer]) -> Void
    ) {
        self.questions = questions
        self._index = index
        self._answers = answers
        self.onSubmit = onSubmit
    }

    public var body: some View {
        let palette = theme.palette(for: colorScheme)

        if !questions.isEmpty {
            let current = min(max(index, 0), questions.count - 1)
            let question = questions[current]

            VStack(alignment: .leading, spacing: 10) {
                ProgressView(value: Double(current + 1), total: Double(questions.count))
                    .accentColor(palette.primary)
                    .accessibilityLabel(Text("Question \(current + 1) of \(questions.count)"))
                Text(question.title).font(.headline).accessibilityAddTraits(.isHeader)
                if let description = question.description {
                    Text(description).font(.subheadline).foregroundColor(palette.mutedForeground)
                }
                input(for: question).id(question.id)
                if (invalidQuestion == question.id || attemptedAlternativeValidation.contains(question.id))
                    && !hasAnswer(to: question) {
                    Text("An answer is required").font(.caption).foregroundColor(palette.destructive)
                }
                HStack {
                    Button("Back") {
                        invalidQuestion = nil
                        navigate(to: current - 1)
                    }
                    .disabled(current == 0)
                    Spacer(minLength: 0)
                    if !question.isRequired {
                        Button("Skip") {
                            replaceAnswer(with: .skipped, for: question)
                            advance(from: current)
                        }
                    }
                    Button(current == questions.count - 1 ? "Submit" : "Next") {
                        if question.isRequired && question.alternativeInput != nil {
                            attemptedAlternativeValidation.insert(question.id)
                        }
                        if question.isRequired && !hasAnswer(to: question) {
                            invalidQuestion = question.id
                        } else {
                            advance(from: current)
                        }
                    }
                }
            }
            .foregroundColor(palette.foreground)
            .padding(14)
            .background(RoundedRectangle(cornerRadius: theme.cornerRadius).fill(palette.card))
            .onAppear { reconcileAnswers(answers) }
            .onChange(of: answers, perform: reconcileAnswers)
            .onChange(of: index) { newIndex in
                if newIndex == 0 && requestedIndex != newIndex && answers.isEmpty {
                    clearLocalAnswers()
                }
                requestedIndex = nil
            }
        }
    }

    @ViewBuilder
    private func input(for question: Question) -> some View {
        switch question.kind {
        case let .single(choices):
            ForEach(choices) { choice in
                let selected = answers[question.id] == .single(choice.value)
                Button {
                    replaceAnswer(with: .single(choice.value), for: question)
                } label: {
                    Label(choice.title, systemImage: selected ? "largecircle.fill.circle" : "circle")
                }
                .buttonStyle(PlainButtonStyle())
                .disabled(!choice.isEnabled)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
            if let alternative = question.alternativeInput {
                textField(alternative.placeholder, label: alternative.label, text: alternativeText(for: question.id))
            }
        case let .multiple(choices):
            ForEach(choices) { choice in
                Toggle(choice.title, isOn: Binding(
                    get: { multipleAnswers(question.id).contains(choice.value) },
                    set: { selected in
                        var values = multipleAnswers(question.id)
                        if selected { values.insert(choice.value) } else { values.remove(choice.value) }
                        writeAnswer(.multiple(values), for: question.id)
                    }
                ))
                .disabled(!choice.isEnabled)
            }
        case let .text(placeholder):
            textField(placeholder, label: question.title, text: Binding(
                get: {
                    guard case let .text(value) = answers[question.id] else { return "" }
                    return value
                },
                set: { writeAnswer(.text($0), for: question.id) }
            ))
        }
    }

    private func textField(_ placeholder: String, label: String, text: Binding<String>) -> some View {
        TextField(placeholder, text: text)
            .textFieldStyle(RoundedBorderTextFieldStyle())
            .accessibilityLabel(Text(label))
    }

    private func replaceAnswer(with answer: Answer, for question: Question) {
        if question.alternativeInput != nil, case let .text(value) = answers[question.id] {
            alternativeDrafts[question.id] = value
        }
        writeAnswer(answer, for: question.id)
    }

    private func alternativeText(for id: String) -> Binding<String> {
        Binding(
            get: {
                if case let .text(value) = answers[id] { return value }
                return alternativeDrafts[id] ?? ""
            },
            set: { value in
                if hasText(value) {
                    let answer = Answer.text(value)
                    writeAnswer(answer, for: id)
                    if answers[id] == answer { alternativeDrafts[id] = value }
                } else {
                    alternativeDrafts[id] = value
                    switch answers[id] {
                    case .text(_), .skipped: writeAnswer(nil, for: id)
                    default: break
                    }
                }
            }
        )
    }

    private func writeAnswer(_ answer: Answer?, for id: String) {
        answers[id] = answer
        // Only a write accepted by the binding belongs to this view's interaction.
        if answers[id] == answer { observedAnswers[id] = answer }
    }

    private func reconcileAnswers(_ current: [String: Answer]) {
        let previous = observedAnswers
        observedAnswers = current
        guard previous != current else { return }

        if current.isEmpty {
            clearLocalAnswers()
        } else {
            for id in Set(previous.keys).union(current.keys) where previous[id] != current[id] {
                alternativeDrafts[id] = nil
                attemptedAlternativeValidation.remove(id)
                if invalidQuestion == id { invalidQuestion = nil }
            }
        }
    }

    private func clearLocalAnswers() {
        alternativeDrafts.removeAll()
        attemptedAlternativeValidation.removeAll()
        invalidQuestion = nil
    }

    private func navigate(to destination: Int) {
        let previous = index
        index = destination
        requestedIndex = index == destination && index != previous ? destination : nil
    }

    private func hasText(_ value: String) -> Bool {
        !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func multipleAnswers(_ id: String) -> Set<String> {
        guard case let .multiple(values) = answers[id] else { return [] }
        return values
    }

    private func hasAnswer(to question: Question) -> Bool {
        switch (question.kind, answers[question.id]) {
        case let (.single(choices), .single(value)):
            return choices.contains { $0.value == value && $0.isEnabled }
        case let (.multiple(choices), .multiple(values)):
            return choices.contains { values.contains($0.value) && $0.isEnabled }
        case let (.single(_), .text(value)) where question.alternativeInput != nil:
            return hasText(value)
        case let (.text, .text(value)):
            return hasText(value)
        default:
            return false
        }
    }

    private func advance(from current: Int) {
        invalidQuestion = nil
        if current < questions.count - 1 {
            navigate(to: current + 1)
        } else if let missing = questions.firstIndex(where: { $0.isRequired && !hasAnswer(to: $0) }) {
            navigate(to: missing)
            invalidQuestion = questions[missing].id
            if questions[missing].alternativeInput != nil {
                attemptedAlternativeValidation.insert(questions[missing].id)
            }
        } else {
            onSubmit(answers)
        }
    }
}
