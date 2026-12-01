import Foundation
import Vision

let screenshot = URL(fileURLWithPath: CommandLine.arguments[1])
let request = VNRecognizeTextRequest()
request.recognitionLevel = .accurate
// The controls are at the top. Inspect only the system caption area at the bottom.
request.regionOfInterest = CGRect(x: 0, y: 0, width: 1, height: 0.24)
try VNImageRequestHandler(url: screenshot).perform([request])
for observation in request.results ?? [] {
    if let text = observation.topCandidates(1).first {
        print(text.string)
    }
}
