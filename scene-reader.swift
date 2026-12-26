// What Vision reads in each jacket: labels for the whole and for parts, lettering,
// faces, people, things in front, the horizon. Reading only; nothing is drawn.
//   scene-reader <folder with pictures> <answers>
import AppKit
import Foundation
import Vision

let a = CommandLine.arguments
let files = try FileManager.default.contentsOfDirectory(atPath: a[1]).filter { !$0.hasSuffix(".json") }.sorted()

func box(_ b: CGRect) -> [Double] { 
    let v: [Double] = [Double(b.minX), 1-Double(b.maxY), Double(b.width), Double(b.height)]
    return v.map { (x: Double) -> Double in (x*10000).rounded()/10000 }
} // top left

func plane(_ buffer: CVPixelBuffer, _ name: String, _ out: URL) throws {
    CVPixelBufferLockBaseAddress(buffer, .readOnly); defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
    let w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer), row = CVPixelBufferGetBytesPerRow(buffer)
    guard let base = CVPixelBufferGetBaseAddress(buffer) else { return }
    let float = CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_OneComponent32Float
    var pixels = [UInt8](); let n = 384                          // enough to know what stands where
    for y in 0..<n { for x in 0..<n {
        let line = base + (y*h/n)*row, i = x*w/n
        pixels.append(float ? UInt8(max(Float(0), min(Float(1), line.assumingMemoryBound(to: Float.self)[i]))*Float(255)) : line.assumingMemoryBound(to: UInt8.self)[i])
    } }
    let grey = CGImage(width: n, height: n, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: n, space: CGColorSpaceCreateDeviceGray(),
                       bitmapInfo: CGBitmapInfo(rawValue: 0), provider: CGDataProvider(data: Data(pixels) as CFData)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    try NSBitmapImageRep(cgImage: grey).representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent(name))
}

for file in files {
    let id = (file as NSString).deletingPathExtension, out = URL(fileURLWithPath: a[2]).appendingPathComponent(id)
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    var note: [String: Any] = [:], failed = [String]()
    guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: a[1]+"/"+file) as CFURL, nil),
          let picture = CGImageSourceCreateImageAtIndex(source, 0, nil) else { print("case=\(id) status=unreadable"); continue }
    let w = picture.width, h = picture.height; note["pixels"] = [w, h]
    func labels(_ r: CGRect) -> [String: Double] {              // r: 0...1, top left
        guard let part = picture.cropping(to: CGRect(x: r.minX*CGFloat(w), y: r.minY*CGFloat(h), width: r.width*CGFloat(w), height: r.height*CGFloat(h))) else { return [:] }
        let ask = VNClassifyImageRequest()
        do { try VNImageRequestHandler(cgImage: part).perform([ask]) } catch { failed.append("labels"); return [:] }
        return Dictionary(uniqueKeysWithValues: (ask.results ?? []).filter { $0.confidence > 0.05 }.prefix(24).map { ($0.identifier, (Double($0.confidence)*1000).rounded()/1000) })
    }
    note["labels"] = ["whole": labels(CGRect(x: 0, y: 0, width: 1, height: 1)),
                      "top": labels(CGRect(x: 0, y: 0, width: 1, height: 0.4)), "bottom": labels(CGRect(x: 0, y: 0.6, width: 1, height: 0.4)),
                      "topEdge": labels(CGRect(x: 0, y: 0, width: 1, height: 0.2)), "bottomEdge": labels(CGRect(x: 0, y: 0.8, width: 1, height: 0.2))]
    let handler = VNImageRequestHandler(cgImage: picture)
    let text = VNRecognizeTextRequest(), faces = VNDetectFaceRectanglesRequest(), horizon = VNDetectHorizonRequest()
    text.recognitionLevel = .accurate; text.recognitionLanguages = ["ja-JP", "en-US"]
    do { try handler.perform([text]); note["text"] = (text.results ?? []).map { t -> [String: Any] in ["box": box(t.boundingBox), "sure": Double(t.confidence)] } } catch { failed.append("text") }
    // Drawn lettering is often not readable as words: look for its shape too, and look closer in four overlapping parts.
    let shapes = VNDetectTextRectanglesRequest(); shapes.reportCharacterBoxes = true
    do { try handler.perform([shapes]); note["letters"] = (shapes.results ?? []).map { box($0.boundingBox) } } catch { failed.append("letters") }
    var closer = [[Double]]()
    for (px, py) in [(0.0, 0.0), (0.4, 0.0), (0.0, 0.4), (0.4, 0.4)] {
        guard let part = picture.cropping(to: CGRect(x: CGFloat(px)*CGFloat(w), y: CGFloat(py)*CGFloat(h), width: 0.6*CGFloat(w), height: 0.6*CGFloat(h))) else { continue }
        let words = VNRecognizeTextRequest(), forms = VNDetectTextRectanglesRequest(); words.recognitionLevel = .accurate; words.recognitionLanguages = ["en-US", "ja-JP"]
        do { try VNImageRequestHandler(cgImage: part).perform([words, forms]) } catch { failed.append("closer"); continue }
        let found: [CGRect] = (words.results ?? []).map { $0.boundingBox } + (forms.results ?? []).map { $0.boundingBox }
        for b in found.map({ box($0) }) { closer.append([px+b[0]*0.6, py+b[1]*0.6, b[2]*0.6, b[3]*0.6]) }
    }
    note["closer"] = closer
    do { try handler.perform([faces]); note["faces"] = (faces.results ?? []).map { box($0.boundingBox) } } catch { failed.append("faces") }
    do { try handler.perform([horizon]); if let r = horizon.results?.first { note["horizon"] = ["angle": Double(r.angle), "sure": Double(r.confidence)] as [String: Double] } } catch { failed.append("horizon") }
    let front = VNGenerateForegroundInstanceMaskRequest(), people = VNGeneratePersonSegmentationRequest()
    people.qualityLevel = .accurate; people.outputPixelFormat = kCVPixelFormatType_OneComponent8
    do { try handler.perform([front])
        if let r = front.results?.first, !r.allInstances.isEmpty {
            note["instances"] = r.allInstances.count
            try plane(try r.generateScaledMaskForImage(forInstances: r.allInstances, from: handler), "front.png", out)
        } } catch { failed.append("front") }
    do { try handler.perform([people]); if let r = people.results?.first { try plane(r.pixelBuffer, "people.png", out) } } catch { failed.append("people") }
    note["failed"] = failed
    try JSONSerialization.data(withJSONObject: note, options: [.sortedKeys, .prettyPrinted]).write(to: out.appendingPathComponent("scene.json"))
    print("case=\(id) status=ok failed=\(failed.count)")
}
