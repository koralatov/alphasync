// Dictionary layout derived from tSoniq’s BSD-licensed ASUserDictionaryFile. See LICENSE.
import Foundation

public struct DictionaryImportReport: Sendable {
    public let acceptedWords: Int
    public let omittedWords: Int
    public let examples: [String]
    public var explanation: String {
        let words = omittedWords == 1 ? "word cannot" : "words cannot"
        let validWords = acceptedWords == 1 ? "distinct valid word remains" : "distinct valid words remain"
        var text = "\(omittedWords.formatted()) \(words) be stored.  The Neo accepts dictionary words of 2 to 20 characters.  \(acceptedWords.formatted()) \(validWords)."
        if !examples.isEmpty { text += "\n\nExamples: " + examples.map { "‘\($0)’" }.joined(separator: ", ") }
        return text
    }
}

public struct DictionaryConversion: Sendable {
    public let data: Data
    public let report: DictionaryImportReport
}

public struct DictionaryImportWarning: Error, LocalizedError, Sendable {
    public let sourceText: String
    public let report: DictionaryImportReport
    public var errorDescription: String? { report.explanation }
}

public enum DictionaryCodec {
    public static let maximum = 65536
    private static let headerSize = 38
    public static func encode(_ text: String) throws -> Data { try convert(text).data }

    public static func convert(_ text: String) throws -> DictionaryConversion {
        let inputSize = text.utf8.count
        guard inputSize <= TextFiles.maximumImportBytes else { throw NeoError.tooLarge(required: inputSize, maximum: maximum) }
        var words = Set<[UInt8]>(), current: [UInt8] = []
        current.reserveCapacity(32)
        var currentLength = 0, storedBytes = headerSize
        var omitted = 0, examples: [String] = []
        func isSeparator(_ byte: UInt8) -> Bool {
            byte == 32 || (9...13).contains(byte) || (33...47).contains(byte) ||
            (58...64).contains(byte) || (91...96).contains(byte) || (123...126).contains(byte)
        }
        func finish() throws {
            if (2...20).contains(currentLength) {
                if words.insert(current).inserted {
                    storedBytes += currentLength
                    guard storedBytes <= maximum else { throw NeoError.tooLarge(required: storedBytes, maximum: maximum) }
                }
            } else if currentLength > 0 {
                omitted += 1
                if examples.count < 3 {
                    var example = String(String.UnicodeScalarView(current.map(NeoCharacters.decode)))
                    if currentLength > 32 { example += "…" }
                    examples.append(example)
                }
            }
            current.removeAll(keepingCapacity: true)
            currentLength = 0
        }
        for scalar in text.unicodeScalars {
            if scalar.value == 0xfeff { continue }
            let byte: UInt8 = [9, 10, 13].contains(scalar.value) ? 32 : try NeoCharacters.encode(scalar)
            guard byte != 0 else {
                throw NeoError.device("The Neo cannot store ‘■’ (U+25A0) in a dictionary word.  Remove it and try again.")
            }
            if isSeparator(byte) { try finish() }
            else {
                currentLength += 1
                if current.count < 32 { current.append(byte) }
            }
        }
        try finish()
        var header = Data(capacity: headerSize)
        var body = Data(capacity: storedBytes - headerSize)
        let byLength = Dictionary(grouping: words, by: \.count)
        for length in 2...20 {
            let offset = headerSize + body.count
            guard offset <= 65535 else { throw NeoError.tooLarge(required: offset, maximum: maximum) }
            header.appendBigEndian(UInt32(offset), width: 2)
            for word in (byLength[length] ?? []).sorted(by: { $0.lexicographicallyPrecedes($1) }) {
                body.append(contentsOf: word)
            }
        }
        return DictionaryConversion(data: header + body, report: DictionaryImportReport(acceptedWords: words.count, omittedWords: omitted, examples: examples))
    }

    public static func decode(_ data: Data) throws -> String {
        guard (headerSize...maximum).contains(data.count) else { throw NeoError.invalidData("The dictionary has an invalid size.") }
        let r = BinaryReader(data)
        var offsets: [Int] = []
        for index in 0..<19 { offsets.append(Int(try r.integer(at: index * 2, width: 2))) }
        offsets.append(data.count)
        var words: [String] = []
        for index in 0..<19 {
            let start = offsets[index], end = offsets[index + 1], length = index + 2
            guard start >= headerSize, end >= start, end <= data.count, (end - start) % length == 0 else {
                throw NeoError.invalidData("Dictionary word offsets are invalid.")
            }
            for offset in stride(from: start, to: end, by: length) {
                let bytes = try r.data(at: offset, count: length)
                guard !bytes.contains(0) else { throw NeoError.invalidData("A dictionary word contains an invalid zero byte.") }
                words.append(String(String.UnicodeScalarView(bytes.map(NeoCharacters.decode))))
            }
        }
        return words.joined(separator: " ")
    }
}
