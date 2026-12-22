// Run via release-ui.sh, or rerun against the output directory from a previous capture.
// Vision stays local to the Mac. Fail closed if OCR misses a label, and retain the image for inspection.
import Foundation
import Vision

guard CommandLine.arguments.count == 2 else {
    print("Usage: swift Scripts/tests/ReleaseScreens.swift <capture-directory>")
    exit(2)
}
let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
var failures = 0

struct Line {
    let text: String
    let box: CGRect
}

func check(_ name: String, _ matches: ([Line]) -> Bool) throws {
    let url = directory.appendingPathComponent(name + ".png")
    let request = VNRecognizeTextRequest()
    request.usesLanguageCorrection = false
    if name.hasPrefix("fi-"), try request.supportedRecognitionLanguages().contains("fi-FI") {
        request.recognitionLanguages = ["fi-FI", "en-US"]
    }
    try VNImageRequestHandler(url: url).perform([request])
    let lines = (request.results ?? []).compactMap { observation -> Line? in
        guard let text = observation.topCandidates(1).first?.string else { return nil }
        return Line(text: text, box: observation.boundingBox)
    }
    if matches(lines) {
        print("PASS \(name)")
    } else {
        failures += 1
        print("FAIL \(url.path) — recognized \(lines.map(\.text))")
    }
}

for language in ["en", "fi"] {
    let english = language == "en"
    let buttons = english
        ? ["Reset everything", "Discard 1 pick", "Discard 2 picks"]
        : ["Nollaa kaikki", "Hylkää 1 poiminta", "Hylkää 2 poimintaa"]
    for screen in ["albums", "settings"] {
        for (count, button) in buttons.enumerated() {
            try check("\(language)-\(screen)-\(count)") { lines in
                lines.contains { $0.text == button }
            }
        }
    }

    let labels = english ? ["Picked", "Reviewed", "Kept"] : ["Poimittu", "Käyty läpi", "Säilytetty"]
    try check("\(language)-stats") { lines in
        // Pair each standalone number with the caption immediately below it. Vision's origin is bottom left.
        zip(labels, ["2", "5", "40%"]).allSatisfy { label, value in
            guard let caption = lines.first(where: { $0.text == label }) else { return false }
            return lines.contains { line in
                line.text == value && abs(line.box.midX - caption.box.midX) < 0.05 &&
                    line.box.midY > caption.box.midY && line.box.midY - caption.box.midY < 0.08
            }
        }
    }
}
exit(failures == 0 ? 0 : 1)
