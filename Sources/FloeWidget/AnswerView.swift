import FloeWidgetCore
import SwiftUI

/// Opens the row of an agent whose question can be answered here.
struct AnswerButton: View {
    let agent: Agent
    let open: () -> Void

    var body: some View {
        Button("Answer", action: open)
            .buttonStyle(AnswerButtonStyle(tint: Status.blocked.color))
            .help("Answer its question here")
            .accessibilityLabel("Answer \(agent.name)")
            .frame(maxWidth: .infinity, alignment: .leading)
            // In line with the text of the row above it.
            .padding(.leading, 28)
            .padding(.top, 1)
            .padding(.bottom, 6)
    }
}

/// What an agent asks, and the ways to answer it.
struct AnswerView: View {
    let agent: Agent
    let question: Question
    let floe: Floe
    let refresh: () -> Void

    var body: some View {
        // Another question starts over: its own draft, no keyboard focus, and
        // no click that was on its way to the one before.
        QuestionView(agent: agent, question: question, floe: floe, refresh: refresh).id(question)
    }
}

private struct QuestionView: View {
    let agent: Agent
    let question: Question
    let floe: Floe
    let refresh: () -> Void

    private static let height: CGFloat = 340

    @ObservedObject private var desk = AnswerDesk.shared
    @FocusState private var focus: Int?
    @State private var aim = Aim()
    @State private var hasMore = false

    private var delivery: Answers.Delivery? { desk.answers.delivery(for: question, of: agent.id) }
    private var canSend: Bool { desk.answers.canSend(to: question, of: agent.id) }

    /// What to show as chosen: the answer on its way, or the one being made.
    private var answer: Answer {
        switch delivery {
        case .sending(let answer), .sent(let answer): return answer
        case .failed, nil: return desk.answers.draft(for: question, of: agent.id)
        }
    }

    private var progress: Progress? {
        switch delivery {
        case .sending: return .sending
        case .sent: return .sent
        case .failed, nil: return nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Capped(height: Self.height) {
                ScrollView {
                    items.background(GeometryReader { g in
                        let below = g.frame(in: .named("question")).maxY - Self.height
                        Color.clear.onChange(of: below > 0.5, initial: true) { _, now in hasMore = now }
                    })
                }
                .scrollIndicators(.never)
                .scrollBounceBehavior(.basedOnSize)
                .coordinateSpace(.named("question"))
                .mask { fade }
                .overlay(alignment: .bottom) {
                    if hasMore {
                        Image(systemName: "chevron.compact.down")
                            .font(.system(size: 16, weight: .semibold))
                            .padding(.bottom, 2)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
            }
            if !question.takesOneChoice { footer }
            if case .failed(_, let message) = delivery { problem(message) }
        }
        .padding(.top, 2)
        .background(GeometryReader { g in
            Color.clear.onChange(of: g.frame(in: .global).origin) { aim.lose() }
        })
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Question from \(agent.name)")
    }

    /// Shows that there is more to scroll to.
    private var fade: some View {
        VStack(spacing: 0) {
            Color.black
            LinearGradient(colors: [.black, .black.opacity(hasMore ? 0 : 1)], startPoint: .top, endPoint: .bottom)
                .frame(height: 36)
        }
    }

    private var items: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(question.items.indices, id: \.self) { i in
                VStack(alignment: .leading, spacing: 4) {
                    asked(question.items[i]).padding(.bottom, 2)
                    ForEach(question.items[i].options.indices, id: \.self) { option(j: $0, of: i) }
                    if question.items[i].freeText { field(i) }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func asked(_ item: Question.Item) -> some View {
        if question.kind == .permission {
            Label(item.header.isEmpty ? "Permission" : "Permission · \(item.header)", systemImage: "hand.raised.fill")
                .labelStyle(CloseLabel())
                .font(.system(size: 11, weight: .semibold))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            // All of it, however long: this is what gets approved.
            Text(item.text.isEmpty ? agent.message : item.text)
                .font(.system(size: 11, design: .monospaced))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
                .background(.primary.opacity(0.07), in: Self.shape)
                .overlay(Self.shape.strokeBorder(Status.blocked.color.opacity(0.5)))
            if let dir = item.dir, !dir.isEmpty {
                Text("Runs in " + (dir as NSString).abbreviatingWithTildeInPath)
                    .font(.system(size: 11))
                    .foregroundStyle(Color.quiet)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 8)
            }
        } else {
            VStack(alignment: .leading, spacing: 1) {
                if !item.header.isEmpty {
                    Text(item.header).font(.system(size: 11)).foregroundStyle(Color.quiet)
                }
                Text(item.text).font(.system(size: 12, weight: .medium))
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
        }
    }

    private func option(j: Int, of i: Int) -> some View {
        let item = question.items[i]
        let option = item.options[j]
        let chosen = answer.isChosen(j, of: i)
        let notes = [option.description, option.inWindow ? "Only in its window" : ""].filter { !$0.isEmpty }
        return Button { choose(j, of: i) } label: {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if !question.takesOneChoice {
                    Image(systemName: item.multi ? (chosen ? "checkmark.square.fill" : "square")
                                                 : (chosen ? "largecircle.fill.circle" : "circle"))
                        .font(.system(size: 12))
                        .foregroundStyle(chosen ? .primary : Color.quiet)
                        .frame(width: 14)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(option.label).font(.system(size: 12, weight: .medium))
                    ForEach(notes, id: \.self) { Text($0).font(.system(size: 11)).foregroundStyle(Color.quiet) }
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                // Always there, so that the text does not wrap anew on a click.
                if question.takesOneChoice { ProgressMark(progress: chosen ? progress : nil) }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
        }
        .buttonStyle(OptionStyle(chosen: chosen))
        .disabled(!canSend || option.inWindow)
        .accessibilityLabel(([option.label] + notes).joined(separator: ", "))
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .accessibilityHint(question.takesOneChoice ? "Sends this answer" : "")
    }

    private func field(_ i: Int) -> some View {
        let text = Binding(get: { answer.typed(for: i) }, set: { new in edit { $0.type(new, for: i) } })
        let title = question.items[i].options.isEmpty ? "Type your answer" : "Type another answer"
        let ready = canSend && answer.usesTyped(for: i)
        return HStack(alignment: .bottom, spacing: 4) {
            TextField(title, text: text, prompt: Text(title).foregroundStyle(.primary.opacity(0.55)), axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .lineLimit(1...4)
                .focused($focus, equals: i)
                .accessibilityLabel("\(title): \(question.items[i].text)")
                .onSubmit { send(answer) }
                .disabled(!canSend)
                // Dim while it is not the answer: its hint would look like an
                // option, and text stays when an option is chosen instead.
                .opacity(answer.usesTyped(for: i) || focus == i ? 1 : canSend ? 0.65 : 0.45)
                .padding(.vertical, 5)
            if question.takesOneChoice {
                Button { if aim.isGood() { send(answer) } } label: {
                    Group {
                        if let progress, answer.usesTyped(for: i) {
                            ProgressMark(progress: progress)
                        } else {
                            Image(systemName: "arrow.up.circle.fill")
                                .font(.system(size: 16))
                                .foregroundStyle(.primary.opacity(ready ? 0.9 : 0.3))
                        }
                    }
                    .frame(width: 20, height: 25)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!ready)
                .help("Answer")
                .accessibilityLabel("Send this answer")
            }
        }
        .padding(.leading, 8)
        .padding(.trailing, 4)
        .background(.primary.opacity(0.08), in: Self.shape)
        .overlay(Self.shape.strokeBorder(.primary.opacity(focus == i ? 0.45 : 0.12)))
        .contentShape(Self.shape)
        // Clicks beside the text count too.
        .onTapGesture { focus = i }
    }

    private var footer: some View {
        HStack(spacing: 6) {
            if progress != nil { ProgressMark(progress: progress) }
            Text(status)
                .font(.system(size: 11))
                .monospacedDigit()
                .foregroundStyle(Color.quiet)
            Spacer(minLength: 0)
            Button("Answer") { if aim.isGood() { send(answer) } }
                .buttonStyle(AnswerButtonStyle(tint: .primary))
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!canSend || !answer.isComplete)
                .help("Send the answer (Command-Return)")
        }
    }

    private var status: String {
        switch progress {
        case .sending: return "Answering…"
        case .sent: return "Answered"
        case nil: return question.items.count == 1 ? "Choose any number" : "\(answer.answered) of \(question.items.count) answered"
        }
    }

    private func problem(_ message: String) -> some View {
        Text(message)
            .font(.system(size: 11))
            .foregroundStyle(Status.blocked.color)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 8)
    }

    fileprivate static let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)

    private func edit(_ change: (inout Answer) -> Void) {
        guard canSend else { return }
        let old = answer
        var new = old
        change(&new)
        if new != old { desk.answers.keep(new, for: agent.id) }
    }

    private func choose(_ option: Int, of item: Int) {
        guard aim.isGood() else { return }
        if question.takesOneChoice {
            // Not kept: if floe refuses it, nothing stays chosen.
            var new = answer
            new.choose(option, of: item)
            send(new)
        } else {
            edit { $0.choose(option, of: item) }
        }
    }

    private func send(_ answer: Answer) {
        desk.send(answer, to: agent, floe: floe, done: refresh)
    }
}

/// The answers of all agents. Closing a row destroys its view, so this
/// outlives it: opening the row again must neither lose what was chosen nor
/// allow answering twice.
private final class AnswerDesk: ObservableObject {
    static let shared = AnswerDesk()

    @Published var answers = Answers()

    func send(_ answer: Answer, to agent: Agent, floe: Floe, done: @escaping () -> Void) {
        guard answers.begin(answer, for: agent.id) else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            var problem: String?
            do { try floe.answer(agent, with: answer) } catch {
                let message = (error as? FloeError)?.message ?? ""
                problem = message.isEmpty ? "Could not send the answer" : message
            }
            DispatchQueue.main.async {
                self.answers.finish(answer, for: agent.id, problem: problem)
                done()
            }
            // By then the question is gone, unless the answer did not take.
            DispatchQueue.main.asyncAfter(deadline: .now() + 10) { self.answers.reopen(answer, for: agent.id) }
        }
    }
}

private enum Progress { case sending, sent }

private struct ProgressMark: View {
    let progress: Progress?

    var body: some View {
        Group {
            switch progress {
            case .sending: ProgressView().controlSize(.mini).accessibilityLabel("Sending")
            case .sent: Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).accessibilityLabel("Answered")
            case nil: Color.clear
            }
        }
        .frame(width: 14, height: 12)
    }
}

/// As tall as what is in it, up to a height.
private struct Capped: Layout {
    let height: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        let ideal = subviews[0].sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        return CGSize(width: proposal.width ?? ideal.width, height: min(ideal.height, height))
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        subviews[0].place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

/// An orange icon close to its title.
private struct CloseLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            configuration.icon.foregroundStyle(Status.blocked.color)
            configuration.title
        }
    }
}

private struct OptionStyle: ButtonStyle {
    let chosen: Bool
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        let shape = QuestionView.shape
        let fill = configuration.isPressed ? 0.24 : chosen ? 0.18 : hovering && isEnabled ? 0.15 : 0.09
        configuration.label
            .background(.primary.opacity(fill), in: shape)
            .overlay(shape.strokeBorder(.primary.opacity(chosen ? 0.4 : 0)))
            .opacity(isEnabled || chosen ? 1 : 0.45)
            .contentShape([.interaction, .focusEffect], shape)
            .onHover { hovering = $0 }
    }
}

private struct AnswerButtonStyle: ButtonStyle {
    let tint: Color
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        configuration.label
            .font(.system(size: 11, weight: .semibold))
            .padding(.horizontal, 10)
            .frame(height: 20)
            .background(tint.opacity(configuration.isPressed ? 0.4 : hovering && isEnabled ? 0.32 : 0.22), in: shape)
            .opacity(isEnabled ? 1 : 0.45)
            .contentShape([.interaction, .focusEffect], shape)
            .onHover { hovering = $0 }
    }
}
