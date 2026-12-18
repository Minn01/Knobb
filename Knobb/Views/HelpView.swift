import SwiftUI

/// Help screen: intro, how it works, and an accordion of questions.
struct HelpView: View {
    var onBack: () -> Void
    var onShowWelcome: () -> Void

    /// Index of the open question (one at a time, first open by default).
    @State private var openIndex: Int? = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            BackButton(action: onBack)

            Text(HelpContent.title)
                .font(.system(size: 26, weight: .bold, design: .default))
                .tracking(-0.6)
                .foregroundStyle(Theme.primaryText)
                .padding(.top, 14)

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(HelpContent.intro)
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 6)

                    SectionLabel(text: "How it works").padding(.top, 20)

                    VStack(spacing: 0) {
                        Divider().overlay(Theme.divider)
                        ForEach(Array(HelpContent.steps.enumerated()), id: \.offset) { index, step in
                            HStack(spacing: 14) {
                                Text(String(format: "%02d", index + 1))
                                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                                    .foregroundStyle(Theme.accent)
                                Text(step)
                                    .font(.system(size: 13))
                                    .foregroundStyle(Theme.primaryText)
                                Spacer()
                            }
                            .padding(.vertical, 12)
                            Divider().overlay(Theme.divider)
                        }
                    }
                    .padding(.top, 6)

                    SectionLabel(text: "Questions").padding(.top, 20)

                    VStack(spacing: 0) {
                        Divider().overlay(Theme.divider)
                        ForEach(Array(HelpContent.questions.enumerated()), id: \.element.id) { index, item in
                            QuestionRow(item: item, isOpen: openIndex == index) {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    openIndex = openIndex == index ? nil : index
                                }
                            }
                            Divider().overlay(Theme.divider)
                        }
                    }
                    .padding(.top, 6)
                }
            }
            .scrollIndicators(.hidden)

            PillButton(title: "Show welcome again", action: onShowWelcome)
                .padding(.top, 12)

            HStack {
                Text(HelpContent.versionText)
                Spacer()
                Text(HelpContent.footerRight)
            }
            .font(.system(size: 12))
            .foregroundStyle(Theme.secondaryText)
            .padding(.top, 12)
        }
        .padding(20)
    }
}

private struct SectionLabel: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(Theme.secondaryText)
    }
}

private struct QuestionRow: View {
    let item: HelpContent.Question
    let isOpen: Bool
    let toggle: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(action: toggle) {
                HStack(alignment: .top) {
                    Text(item.question)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.primaryText)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 8)
                    Image(systemName: isOpen ? "chevron.down" : "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.secondaryText)
                        .padding(.top, 2)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isOpen {
                Text(item.answer)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 12)
    }
}

#Preview {
    HelpView(onBack: {}, onShowWelcome: {})
        .frame(width: 360, height: 560)
        .background(Theme.background)
}
