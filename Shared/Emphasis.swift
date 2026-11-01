import Foundation

/// An example sentence with its word in bold, as a word's page sets its examples, and its widget the one it shows: the
/// word found by its stem, so an example saying "procrastinating" has it in bold for "procrastinate".
func emphasizing(_ word: String, in sentence: String) -> AttributedString {
    var attributed = AttributedString(sentence)
    let stem = String(word.lowercased().prefix(max(word.count - 2, 3)))
    if let range = attributed.range(of: stem, options: .caseInsensitive) {
        var end = range.upperBound
        while end < attributed.endIndex, attributed.characters[end].isLetter {
            end = attributed.characters.index(after: end)
        }
        attributed[range.lowerBound..<end].inlinePresentationIntent = .stronglyEmphasized
    }
    return attributed
}
