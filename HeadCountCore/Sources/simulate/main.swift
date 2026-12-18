// Dev tool: sweep a simulated phone view across a group photo and report the count.
// usage: simulate <FaceEmbedder.mlpackage> <photo> <same> <different> [sweeps=2] [fps=10] [blur px=0] [minConfidence] [record.json] [sheet.png]
import CoreImage
import CoreML
import Foundation
import HeadCountCore
import ImageIO

let a = CommandLine.arguments
func arg(_ i: Int, _ d: Double) -> Double { a.count > i ? Double(a[i])! : d }
var limits = FaceEngine.Limits()
limits.minConfidence = Float(arg(8, Double(limits.minConfidence)))
let engine = try FaceEngine(modelURL: try MLModel.compileModel(at: URL(fileURLWithPath: a[1])), limits: limits)
let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: a[2]) as CFURL, nil)!
let photo = CGImageSourceCreateImageAtIndex(source, 0, nil)!
var settings = HeadCounter.Settings.sface
settings.same = Float(a[3])!
settings.different = Float(a[4])!
var counter = HeadCounter(settings: settings)
let sweeps = arg(5, 2), fps = arg(6, 10), blur = arg(7, 0)
let context = CIContext()
var recording: [[Sighting]] = []
var portraits: [Int: CGImage] = [:]
var spent: [Double] = []
var faces = 0
for i in 0..<Int(sweeps * 12 * fps) {
    let t = Double(i) / fps
    var shot = PanPath.frame(of: photo, at: t)!
    if blur > 0 {
        let ci = CIImage(cgImage: shot)
        shot = context.createCGImage(ci.clampedToExtent().applyingFilter("CIMotionBlur", parameters: ["inputRadius": blur]), from: ci.extent)!
    }
    let start = ContinuousClock.now
    let result = try engine.analyze(shot)
    spent.append((ContinuousClock.now - start) / .milliseconds(1))
    recording.append(result.sightings)
    faces = max(faces, result.sightings.count)
    for a in counter.process(result.sightings, at: t).added { portraits[a.person] = result.portraits[a.sighting] }
}
if a.count > 9 { try JSONEncoder().encode(recording).write(to: URL(fileURLWithPath: a[9])) }
if a.count > 10 {
    writeContactSheet(counter.people.compactMap { p in p.ignored ? nil : portraits[p.id].map { (p.id, p.possibleDuplicateOf != nil, $0) } }, to: a[10])
}
spent.sort()
print("counted \(counter.confirmedCount), to check \(counter.unsure.count), max faces in one frame \(faces), frame ms median \(Int(spent[spent.count / 2])) p95 \(Int(spent[spent.count * 95 / 100]))")
