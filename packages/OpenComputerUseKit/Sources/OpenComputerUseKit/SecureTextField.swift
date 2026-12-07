import ApplicationServices

/// Password fields.
///
/// AppKit answers "" for a secure field's value, and type_text once took that as the field's text: it wrote the typed
/// characters back as the whole value and so wiped the password. An app that answers the value in clear would put the
/// secret into snapshots instead. Both are closed by classifying the element first: type_text posts keys to a secure
/// field, and the snapshot accessor drops its value and selected text.
///
/// Classification fails open: when neither the role nor the subrole can be read, the element is not treated as secure.

/// The role some apps report for a password field instead of the subrole. The SDK has no constant for it.
private let secureTextFieldRole = "AXSecureTextField"

/// Pure. Whether the role or the subrole marks a password field.
func isSecureTextElement(role: String?, subrole: String?) -> Bool {
    role == secureTextFieldRole || subrole == kAXSecureTextFieldSubrole as String
}

/// Pure. Whether the attribute carries a text field's content, which a password field must never reveal.
func isSecretTextAttribute(_ attribute: String) -> Bool {
    attribute == kAXValueAttribute as String || attribute == kAXSelectedTextAttribute as String
}
