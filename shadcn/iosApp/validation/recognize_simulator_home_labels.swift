import Foundation
import Vision

guard CommandLine.arguments.count == 2 else {
    fatalError("Expected the path of an iPad simulator screenshot")
}

struct Observation: Encodable {
    var text: String
    var confidence: Float
    var x: CGFloat
    var y: CGFloat
    var width: CGFloat
    var height: CGFloat
}

let request = VNRecognizeTextRequest()
request.recognitionLevel = .accurate
request.recognitionLanguages = ["en-US"]
request.usesLanguageCorrection = false
let screenshot = URL(fileURLWithPath: CommandLine.arguments[1])
try VNImageRequestHandler(url: screenshot, options: [:]).perform([request])
let observations = (request.results ?? []).compactMap { result -> Observation? in
    guard let candidate = result.topCandidates(1).first else { return nil }
    let frame = result.boundingBox
    return Observation(text: candidate.string, confidence: candidate.confidence,
                       x: frame.minX, y: 1 - frame.maxY, width: frame.width, height: frame.height)
}
FileHandle.standardOutput.write(try JSONEncoder().encode(observations))
