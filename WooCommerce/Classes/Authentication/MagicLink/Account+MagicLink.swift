import Foundation
import Yosemite

extension Account {
    /// `requestedAccount` is what the merchant typed: an email or a username, possibly with different case or stray spaces.
    func matches(requestedAccount: String) -> Bool {
        // `caseInsensitiveCompare` is too loose here: it treats "ß" and "ss" as equal, which are different addresses.
        let requested = requestedAccount.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return requested.isNotEmpty && [email, username].contains { $0.lowercased() == requested }
    }
}
