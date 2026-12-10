import Foundation

/// Compares spoken words against a requested script word-for-word while normalizing letter case,
/// punctuation, Unicode digit scripts, full-width characters, English comma-grouped thousands,
/// and locale-spelled numbers.
public func saidMatches(_ said: String, _ script: String, language: String) -> Bool {
    let left = SaidNormalizer.tokens(said, language: language)
    let right = SaidNormalizer.tokens(script, language: language)
    guard !left.isEmpty, !right.isEmpty else { return false }
    return left == right
}

private enum SaidNormalizer {
    private static let englishGrouped = try! NSRegularExpression(pattern: #"^\d{1,3}(,\d{3})+$"#)

    static func tokens(_ text: String, language: String) -> [String] {
        let isEnglish = language.lowercased().hasPrefix("en")
        let normalized = normalizeWidthAndDigits(text)
        let rawWords = splitRawWords(normalized)

        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: language)
        formatter.numberStyle = .spellOut

        var out: [String] = []
        for word in rawWords {
            if isEnglish, matchesEnglishGroupedNumber(word) {
                let digits = word.replacingOccurrences(of: ",", with: "")
                out.append(contentsOf: expandNumberToken(digits, formatter: formatter))
                continue
            }
            // Non-English grouping or decimal-like punctuation inside digits stays distinct from plain digits.
            if containsDigitAndInternalSeparator(word) {
                out.append(word.lowercased())
                continue
            }
            for piece in splitAlphaNumericPieces(word) {
                if piece.allSatisfy(isASCIIDigit) {
                    out.append(contentsOf: expandNumberToken(piece, formatter: formatter))
                } else {
                    out.append(piece)
                }
            }
        }
        return out
    }

    private static func expandNumberToken(_ digits: String, formatter: NumberFormatter) -> [String] {
        guard let value = Int64(digits),
              let spelled = formatter.string(from: NSNumber(value: value))
        else {
            return [digits]
        }
        let cleaned = spelled.replacingOccurrences(of: "\u{00AD}", with: "")
        let pieces = splitAlphaNumericPieces(cleaned)
        return pieces.isEmpty ? [digits] : pieces
    }

    private static func normalizeWidthAndDigits(_ text: String) -> String {
        let folded = text.precomposedStringWithCompatibilityMapping
        var result = String()
        result.reserveCapacity(folded.count)
        for scalar in folded.unicodeScalars {
            if let ascii = asciiDigit(for: scalar) {
                result.append(ascii)
            } else {
                result.unicodeScalars.append(scalar)
            }
        }
        return result
    }

    private static func asciiDigit(for scalar: UnicodeScalar) -> Character? {
        let v = scalar.value
        if v >= 0x30 && v <= 0x39 { return Character(scalar) }
        if v >= 0x0660 && v <= 0x0669 { return Character(UnicodeScalar(0x30 + (v - 0x0660))!) }
        if v >= 0x06F0 && v <= 0x06F9 { return Character(UnicodeScalar(0x30 + (v - 0x06F0))!) }
        if v >= 0x0966 && v <= 0x096F { return Character(UnicodeScalar(0x30 + (v - 0x0966))!) }
        return nil
    }

    private static func splitRawWords(_ text: String) -> [String] {
        var words: [String] = []
        var current = ""
        let chars = Array(text)
        func flush() {
            let trimmed = current.trimmingCharacters(in: CharacterSet.punctuationCharacters.union(.symbols))
            if !trimmed.isEmpty { words.append(trimmed) }
            current = ""
        }
        for i in chars.indices {
            let ch = chars[i]
            if ch.isWhitespace {
                if (ch == "\u{202F}" || ch == "\u{00A0}"),
                   i > 0, i + 1 < chars.count,
                   isASCIIDigit(chars[i - 1]), isASCIIDigit(chars[i + 1]) {
                    current.append(ch)
                } else {
                    flush()
                }
            } else {
                current.append(ch)
            }
        }
        flush()
        return words
    }

    private static func isASCIIDigit(_ ch: Character) -> Bool {
        ch.unicodeScalars.count == 1 && ch.unicodeScalars.first!.value >= 0x30 && ch.unicodeScalars.first!.value <= 0x39
    }

    private static func matchesEnglishGroupedNumber(_ word: String) -> Bool {
        let range = NSRange(word.startIndex..., in: word)
        return englishGrouped.firstMatch(in: word, range: range) != nil
    }

    private static func containsDigitAndInternalSeparator(_ word: String) -> Bool {
        let hasDigit = word.contains(where: isASCIIDigit)
        guard hasDigit else { return false }
        let seps: Set<Character> = [",", ".", "\u{202F}", "\u{00A0}"]
        return word.contains(where: { seps.contains($0) })
    }

    private static func splitAlphaNumericPieces(_ word: String) -> [String] {
        var pieces: [String] = []
        var current = ""
        var currentIsDigit: Bool?
        func flush() {
            if !current.isEmpty {
                pieces.append(current.lowercased())
                current = ""
            }
            currentIsDigit = nil
        }
        for scalar in word.unicodeScalars {
            if scalar.value == 0x00AD { continue }
            if CharacterSet.letters.contains(scalar) {
                if currentIsDigit == true { flush() }
                currentIsDigit = false
                current.unicodeScalars.append(scalar)
            } else if scalar.value >= 0x30 && scalar.value <= 0x39 {
                if currentIsDigit == false { flush() }
                currentIsDigit = true
                current.unicodeScalars.append(scalar)
            } else {
                flush()
            }
        }
        flush()
        return pieces
    }
}
