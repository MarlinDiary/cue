import CoreServices
import SwiftUI

/// The Mac's own dictionary for a word, offered when the word has no entry: its definition as the Dictionary app's
/// first match gives it, with the way into that app for the rest.
struct SystemDictionaryView: View {
    var term: String
    @Environment(\.dismiss) private var dismiss

    private var definition: String? {
        let range = CFRange(location: 0, length: (term as NSString).length)
        return DCSCopyTextDefinition(nil, term as CFString, range)?.takeRetainedValue() as String?
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(term)
                .font(.largeTitle.bold())
            ScrollView {
                Text(definition ?? String(localized: "No entry in the Mac's dictionary."))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                if let url = URL(string: "dict://\(term.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? term)") {
                    Link("Open in Dictionary", destination: url)
                }
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 520, height: 460)
    }
}
