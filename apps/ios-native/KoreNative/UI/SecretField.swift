import SwiftUI
import UIKit

extension View {
    /// A `SecureField` for a key or a token, kept as it is typed and never
    /// offered to the Passwords app.
    ///
    /// iOS takes every secure field for a sign-in: it reads the field as it
    /// leaves the window and asks "Save Password?" over the page that comes
    /// next. A content type does not stop it (iOS 27), so the field leaves empty.
    func secretField() -> some View {
        textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .background(SecretGuard())
    }
}

private struct SecretGuard: UIViewRepresentable {
    func makeUIView(context: Context) -> SecretGuardView { SecretGuardView() }
    func updateUIView(_ view: SecretGuardView, context: Context) {}
}

/// Behind a secure field: empties it when the page leaves the window, by
/// whichever way, and fills it again if the page comes back. UIKit tells a
/// view behind before the one in front, so the field is empty by its turn.
/// What the page keeps as its text does not change.
final class SecretGuardView: UIView {
    private weak var field: UITextField?
    private var secret: String?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("made in code") }

    override func willMove(toWindow newWindow: UIWindow?) {
        super.willMove(toWindow: newWindow)
        if newWindow == nil {
            field = secureField()
            secret = field?.text
            field?.text = nil
        } else if let secret {
            field?.text = secret
            self.secret = nil
        }
    }

    /// The secure field in the nearest view that holds both.
    private func secureField() -> UITextField? {
        var node = superview
        while let view = node {
            if let field = Self.secureField(in: view) { return field }
            node = view.superview
        }
        return nil
    }

    private static func secureField(in view: UIView) -> UITextField? {
        if let field = view as? UITextField, field.isSecureTextEntry { return field }
        for child in view.subviews { if let field = secureField(in: child) { return field } }
        return nil
    }
}
