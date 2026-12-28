import SwiftUI

/// A date picker that shows an unreadable stored date instead of replacing it with today.
struct StoredDatePicker: View {
    let title: String
    @Binding var input: StoredDateInput
    let range: ClosedRange<Date>?

    init(_ title: String, input: Binding<StoredDateInput>, in range: ClosedRange<Date>? = nil) {
        self.title = title
        _input = input
        self.range = range
    }

    var body: some View {
        if let date = input.date {
            let selection = Binding(get: { input.date ?? date }, set: { input.date = $0 })
            if let range {
                DatePicker(title, selection: selection, in: range, displayedComponents: .date)
            } else {
                DatePicker(title, selection: selection, displayedComponents: .date)
            }
        } else {
            LabeledContent(title) {
                Button("Wybierz datę") { input.startChoosing(in: range) }
                    .accessibilityLabel("Wybierz datę: \(title)")
            }
        }
        if let warning = input.warning {
            Text(warning).font(.caption).foregroundStyle(.orange)
        }
    }
}
