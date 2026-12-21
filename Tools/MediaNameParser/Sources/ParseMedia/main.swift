import Foundation
import MediaNameParser

let arguments = Array(CommandLine.arguments.dropFirst())
let encoder = JSONEncoder()
encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]

if arguments == ["--batch"] {
    // One JSON array per release, in the same order on output.
    while let line = readLine() {
        let paths = try JSONDecoder().decode([String].self, from: Data(line.utf8))
        print(String(decoding: try encoder.encode(MediaNameParser.parse(paths)), as: UTF8.self))
    }
} else if arguments.isEmpty || arguments == ["--help"] {
    print("parse-media <path> [<path> ...]\nparse-media --batch < releases.jsonl")
} else {
    encoder.outputFormatting.insert(.prettyPrinted)
    print(String(decoding: try encoder.encode(MediaNameParser.parse(arguments)), as: UTF8.self))
}
