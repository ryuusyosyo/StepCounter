import SwiftUI

struct StepProgressRingView: View {
    let steps: Int
    let goal: Int

    private var rawProgress: Double {
        guard goal > 0 else { return 0 }
        return Double(steps) / Double(goal)
    }

    private var clampedProgress: Double {
        min(max(rawProgress, 0), 1)
    }

    private var isGoalAchieved: Bool {
        goal > 0 && steps >= goal
    }

    private var percentageText: String {
        "\(Int((rawProgress * 100).rounded()))%"
    }

    private var ringGradient: LinearGradient {
        if isGoalAchieved {
            return LinearGradient(
                colors: [Color.green, Color.mint, Color.teal],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        } else {
            return LinearGradient(
                colors: [Color.teal, Color.green],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.primary.opacity(0.08), lineWidth: 22)

            Circle()
                .trim(from: 0, to: clampedProgress)
                .stroke(
                    ringGradient,
                    style: StrokeStyle(lineWidth: 22, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .animation(.spring(duration: 0.65, bounce: 0.15), value: clampedProgress)

            VStack(spacing: 6) {
                HStack(spacing: 4) {
                    Image(systemName: isGoalAchieved ? "checkmark.seal.fill" : "figure.walk")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(isGoalAchieved ? Color.green : Color.teal)
                    Text(isGoalAchieved ? "已达标" : "今日步数")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                }

                Text(steps.formatted(.number))
                    .font(.system(size: 46, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText(value: Double(steps)))
                    .minimumScaleFactor(0.65)
                    .lineLimit(1)

                Text("目标 \(goal.formatted(.number)) 步 · \(percentageText)")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            .padding(.horizontal, 28)
        }
        .frame(width: 240, height: 240)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("今日步数 \(steps) 步，每日目标 \(goal) 步，完成度 \(percentageText)")
    }
}

#Preview {
    VStack(spacing: 32) {
        StepProgressRingView(steps: 5680, goal: 8000)
        StepProgressRingView(steps: 9420, goal: 8000)
    }
    .padding()
}
