import Foundation
import HorizontalProjectIO

/// Takes out of a written file what Core Graphics and OpenCascade put there
/// that is not the design's, so that a design exports to the same bytes each
/// time: the PDF's dates and the identifier made from them, and the counters
/// OpenCascade keeps for as long as the app runs.
///
/// What stays is what names the software: a PDF's `/Producer` is the macOS
/// version, so the same design exported on another system differs there.
enum HorizontalReproducibleExport {
    /// Blanks `/CreationDate` and `/ModDate` in the PDF at `url` and sets its
    /// `/ID` from the rest of the file. Every change keeps the bytes where
    /// they were, so the cross-reference table still holds. A PDF without
    /// them in the clear is left as it is.
    static func settlePDF(at url: URL) throws {
        var data = try Data(contentsOf: url)
        var changed = false
        for key in ["/CreationDate (", "/ModDate ("] {
            guard let start = data.range(of: Data(key.utf8)),
                  let end = data.range(of: Data(")".utf8), in: start.upperBound..<data.endIndex) else {
                continue
            }
            data.replaceSubrange(start.lowerBound..<end.upperBound, with: Data(repeating: 0x20, count: end.upperBound - start.lowerBound))
            changed = true
        }
        if let start = data.range(of: Data("/ID [".utf8), options: .backwards),
           let end = data.range(of: Data("]".utf8), in: start.upperBound..<data.endIndex) {
            // The hex digits of both identifiers, zeroed, then filled from
            // the digest of the file as it then stands.
            let digits = (start.upperBound..<end.lowerBound).filter { isHexDigit(data[$0]) }
            for index in digits {
                data[index] = 0x30
            }
            let digest = Array(HorizontalProjectTransaction.digest(data).utf8)
            var inIdentifier = 0
            for index in start.upperBound..<end.lowerBound {
                if data[index] == 0x3C {
                    inIdentifier = 0
                } else if isHexDigit(data[index]), !digest.isEmpty {
                    data[index] = digest[inIdentifier % digest.count]
                    inIdentifier += 1
                }
            }
            changed = changed || !digits.isEmpty
        }
        if changed {
            try data.write(to: url, options: .atomic)
        }
    }

    /// Numbers the assembly occurrences of the STEP file at `url` from 1 and
    /// names its products as the first file OpenCascade writes in a run does.
    /// It counts both up for as long as the app runs, so a second export of
    /// the same board was another file.
    static func settleSTEP(at url: URL) throws {
        let data = try Data(contentsOf: url)
        let occurrence = Data("NEXT_ASSEMBLY_USAGE_OCCURRENCE('".utf8)
        let translator = Data("Open CASCADE STEP translator ".utf8)
        var output = Data(capacity: data.count)
        var occurrences = 0
        var changed = false
        var lineStart = data.startIndex
        while lineStart < data.endIndex {
            let lineEnd = data[lineStart...].firstIndex(of: 0x0A).map { $0 + 1 } ?? data.endIndex
            let line = data[lineStart..<lineEnd]
            lineStart = lineEnd
            if let found = line.range(of: occurrence),
               let quote = line[found.upperBound...].firstIndex(of: 0x27) {
                occurrences += 1
                let number = Data(String(occurrences).utf8)
                changed = changed || number != line[found.upperBound..<quote]
                output.append(line[..<found.upperBound])
                output.append(number)
                output.append(line[quote...])
            } else if line.range(of: translator) != nil, var text = String(data: line, encoding: .utf8) {
                // "translator 8.0 3.2": the 3 is the count of files written.
                let settled = text.replacingOccurrences(
                    of: #"(Open CASCADE STEP translator \S+ )\d+\."#, with: "$11.", options: .regularExpression)
                changed = changed || settled != text
                text = settled
                output.append(Data(text.utf8))
            } else {
                output.append(line)
            }
        }
        if changed {
            try output.write(to: url, options: .atomic)
        }
    }

    private static func isHexDigit(_ byte: UInt8) -> Bool {
        (0x30...0x39).contains(byte) || (0x41...0x46).contains(byte) || (0x61...0x66).contains(byte)
    }
}
