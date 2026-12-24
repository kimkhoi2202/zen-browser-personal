import SwiftUI
import UIKit
import ZenDesign

/// The address field. It is a UIKit text field for one reason: it takes the keyboard the
/// moment it reaches the screen, so the keyboard rises together with the panel instead of a
/// beat behind it.
struct SearchField: UIViewRepresentable {
    @Binding var text: String
    let placeholder: String
    /// When editing an existing address, typing should replace it.
    let selectsAllOnFocus: Bool
    let onSubmit: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeUIView(context: Context) -> FocusingTextField {
        let field = FocusingTextField()
        field.selectsAllOnFocus = selectsAllOnFocus
        field.text = text
        field.delegate = context.coordinator
        field.addTarget(context.coordinator, action: #selector(Coordinator.textChanged(_:)), for: .editingChanged)

        // 20 pt medium, as Arc Search sets it, growing with the person's text size.
        field.font = UIFontMetrics(forTextStyle: .title3).scaledFont(for: .systemFont(ofSize: 20, weight: .medium))
        field.adjustsFontForContentSizeCategory = true
        field.textColor = UIColor(ZenColor.textPrimary)
        setPlaceholder(placeholder, on: field)

        field.keyboardType = .webSearch
        field.returnKeyType = .go
        field.enablesReturnKeyAutomatically = true
        field.autocapitalizationType = .none
        field.autocorrectionType = .no
        field.spellCheckingType = .no
        field.smartQuotesType = .no
        field.smartDashesType = .no
        field.clearButtonMode = .never

        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateUIView(_ field: FocusingTextField, context: Context) {
        context.coordinator.parent = self
        if field.text != text {
            field.text = text
        }
        if field.placeholder != placeholder {
            setPlaceholder(placeholder, on: field)
        }
    }

    private func setPlaceholder(_ placeholder: String, on field: UITextField) {
        field.attributedPlaceholder = NSAttributedString(
            string: placeholder,
            attributes: [.foregroundColor: UIColor(ZenColor.textTertiary)]
        )
        field.accessibilityLabel = "Search or enter address"
    }

    @MainActor
    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: SearchField

        init(_ parent: SearchField) {
            self.parent = parent
        }

        @objc func textChanged(_ field: UITextField) {
            parent.text = field.text ?? ""
        }

        func textFieldShouldReturn(_ textField: UITextField) -> Bool {
            parent.onSubmit()
            return false
        }
    }
}

final class FocusingTextField: UITextField {
    var selectsAllOnFocus = false
    private var hasFocusedOnce = false

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil, !hasFocusedOnce else { return }
        hasFocusedOnce = true
        becomeFirstResponder()
        if selectsAllOnFocus {
            selectAll(nil)
        }
    }
}
