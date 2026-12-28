import Charts
import SwiftUI

struct BudgetMonthSummaryCard: View {
    let summary: BudgetMonthSummary
    let selectedCategory: String
    let onSelectCategory: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            incomeSection
            Divider()
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 32) {
                    categorySection.frame(minWidth: 460)
                    historySection.frame(width: 340)
                }
                VStack(alignment: .leading, spacing: 24) {
                    categorySection
                    historySection
                }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 14))
    }

    // MARK: Income split

    private struct Segment: Identifiable {
        let id: String
        let cents: Int
        let color: Color
    }

    private var segments: [Segment] {
        var result = [Segment(id: "Opłacone", cents: summary.paidCents, color: .green),
                      Segment(id: "Do opłacenia", cents: summary.unpaidCents, color: .orange),
                      Segment(id: "Rezerwa", cents: summary.reserveCents, color: .purple)]
        if let remaining = summary.remainingCents, remaining > 0 {
            result.append(Segment(id: "Zostaje", cents: remaining, color: .blue))
        }
        return result.filter { $0.cents > 0 }
    }

    private var incomeSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(summary.incomeCents.map { "Przychód \(Money.format($0))" } ?? "Brak przychodów w tym miesiącu")
                    .font(.headline)
                Spacer()
                if let remaining = summary.remainingCents, remaining < 0 {
                    Label("Brakuje \(Money.format(-remaining))", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red).font(.subheadline.bold())
                }
            }
            let items = segments
            let sum = max(items.reduce(0) { $0 + $1.cents }, 1)
            GeometryReader { proxy in
                let width = max(0, proxy.size.width - CGFloat(max(items.count - 1, 0)) * 2)
                HStack(spacing: 2) {
                    ForEach(items) { segment in
                        segment.color.frame(width: width * CGFloat(segment.cents) / CGFloat(sum))
                    }
                }
            }
            .frame(height: 16)
            .background(.quaternary)
            .clipShape(Capsule())
            .accessibilityHidden(true)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), alignment: .leading)], alignment: .leading, spacing: 8) {
                ForEach(items) { segment in
                    HStack(alignment: .top, spacing: 6) {
                        Circle().fill(segment.color).frame(width: 8, height: 8).padding(.top, 4)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(segment.id).font(.caption).foregroundStyle(.secondary)
                            Text(Money.format(segment.cents)).font(.subheadline.bold()).monospacedDigit()
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    // MARK: Categories

    private var categorySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Na co idą pieniądze").font(.headline)
                Spacer()
                if selectedCategory != "Wszystkie" {
                    Button { onSelectCategory(selectedCategory) } label: {
                        Label("Wyczyść filtr: \(selectedCategory)", systemImage: "xmark.circle.fill")
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                }
            }
            if summary.categories.isEmpty {
                Text("Brak wydatków w tym miesiącu.").foregroundStyle(.secondary)
            }
            let largest = max(summary.categories.first?.totalCents ?? 0, 1)
            ForEach(summary.categories) { category in
                categoryRow(category, largest: largest)
            }
        }
    }

    private func categoryRow(_ category: BudgetMonthSummary.Category, largest: Int) -> some View {
        let selected = category.name == selectedCategory
        let share = Int((Double(category.totalCents) * 100 / Double(max(summary.totalCents, 1))).rounded())
        return Button { onSelectCategory(category.name) } label: {
            HStack(spacing: 10) {
                Text(category.name).lineLimit(1)
                    .fontWeight(selected ? .semibold : .regular)
                    .frame(width: 130, alignment: .leading)
                GeometryReader { proxy in
                    HStack(spacing: 0) {
                        Color.green.frame(width: proxy.size.width * CGFloat(category.paidCents) / CGFloat(largest))
                        Color.orange.frame(width: proxy.size.width * CGFloat(category.unpaidCents) / CGFloat(largest))
                        Spacer(minLength: 0)
                    }
                }
                .frame(height: 10)
                .background(.quaternary)
                .clipShape(Capsule())
                Text(Money.format(category.totalCents)).monospacedDigit().frame(width: 105, alignment: .trailing)
                Text("\(share)%").monospacedDigit().foregroundStyle(.secondary).frame(width: 38, alignment: .trailing)
            }
            .font(.subheadline)
            .padding(.vertical, 4).padding(.horizontal, 6)
            .background(selected ? Color.accentColor.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(category.name): \(Money.format(category.totalCents)), \(share)%, opłacone \(Money.format(category.paidCents)), do opłacenia \(Money.format(category.unpaidCents))")
        .accessibilityHint(selected ? "Usuwa filtr kategorii" : "Filtruje tabelę po tej kategorii")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // MARK: History

    private static let shortMonths = ["sty", "lut", "mar", "kwi", "maj", "cze",
                                      "lip", "sie", "wrz", "paź", "lis", "gru"]

    static func label(for month: String) -> String {
        guard let number = Int(month.suffix(2)), (1...12).contains(number) else { return month }
        return "\(shortMonths[number - 1]) \(month.prefix(4).suffix(2))"
    }

    private var historySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Na tle poprzednich miesięcy").font(.headline)
            Chart {
                ForEach(summary.history) { item in
                    BarMark(x: .value("Miesiąc", Self.label(for: item.month)),
                            y: .value("Wydatki", Double(item.totalCents) / 100))
                        .foregroundStyle(item.month == summary.month ? Color.accentColor : Color.secondary.opacity(0.35))
                        .cornerRadius(4)
                        .accessibilityValue(Money.format(item.totalCents))
                }
                if let average = summary.previousAverageCents {
                    RuleMark(y: .value("Średnia", Double(average) / 100))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(height: 160)
            if let average = summary.previousAverageCents {
                Text("Średnia poprzednich: \(Money.format(average))")
                    .font(.caption).foregroundStyle(.secondary)
                if let difference = summary.differenceFromAverageCents {
                    HStack(spacing: 6) {
                        Image(systemName: difference > 0 ? "arrow.up.circle.fill" : difference < 0 ? "arrow.down.circle.fill" : "equal.circle.fill")
                            .foregroundStyle(difference > 0 ? Color.orange : Color.green)
                            .accessibilityHidden(true)
                        Text(difference == 0 ? "Ten miesiąc jest równy średniej"
                             : "Ten miesiąc: \(Money.format(abs(difference))) \(difference > 0 ? "powyżej" : "poniżej") średniej")
                    }
                    .font(.subheadline.bold())
                }
            } else {
                Text("Brak wcześniejszych miesięcy do porównania.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
