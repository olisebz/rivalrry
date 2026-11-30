import SwiftUI

/// Counter with round – / + buttons (design.md §6.8). Tapping the number opens the keyboard.
struct ScoreStepper: View {
    @Binding var value: Int
    var range: ClosedRange<Int> = 0...99
    var font: Font = .rvScoreLarge
    var label: String

    /// What's typed; "0" disappears when the field gets focus, so typing "11" gives 11, not 110.
    @State private var text = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: Spacing.xs) {
            stepButton("minus", label: "Decrease \(label)") { value = max(range.lowerBound, value - 1) }
                .disabled(value <= range.lowerBound)

            TextField("0", text: $text)
                .keyboardType(.numberPad)
                .focused($isFocused)
                .font(font)
                .multilineTextAlignment(.center)
                .foregroundStyle(Color.rvTextPrimary)
                .frame(minWidth: 52)
                .fixedSize()
                .contentTransition(.numericText())
                .accessibilityLabel(label)
                .accessibilityValue("\(value)")
                .onAppear { text = "\(value)" }
                .onChange(of: isFocused) { _, focused in
                    if focused, value == 0 { text = "" }
                    if !focused { text = "\(value)" }
                }
                .onChange(of: text) { _, newText in
                    let digits = String(newText.filter(\.isNumber).prefix(3))
                    let clamped = min(max(Int(digits) ?? 0, range.lowerBound), range.upperBound)
                    if value != clamped { value = clamped }
                    // Keep the field showing what counts (e.g. 120 -> 99); empty stays empty while typing.
                    let shown = digits.isEmpty ? "" : "\(clamped)"
                    if shown != newText { text = shown }
                }
                // – / + buttons and edits from outside.
                .onChange(of: value) { _, newValue in
                    if !isFocused || (Int(text) ?? 0) != newValue { text = "\(newValue)" }
                }

            stepButton("plus", label: "Increase \(label)") { value = min(range.upperBound, value + 1) }
                .disabled(value >= range.upperBound)
        }
        .sensoryFeedback(.selection, trigger: value)
    }

    private func stepButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(.spring(duration: 0.3)) { action() }
        } label: {
            Image(systemName: symbol)
                .font(.body.weight(.medium))
                .foregroundStyle(Color.rvTextPrimary)
                .frame(width: 36, height: 36)
                .background(Color.rvSurface, in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// Grey full-width button (design.md §6.1 "Secondary"), e.g. "Add Set".
struct SecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .frame(maxWidth: .infinity, minHeight: 44)
            .foregroundStyle(Color.rvTextPrimary)
            .background(Color.rvSurface, in: RoundedRectangle(cornerRadius: Radius.button, style: .continuous))
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.spring(duration: 0.3), value: configuration.isPressed)
    }
}
