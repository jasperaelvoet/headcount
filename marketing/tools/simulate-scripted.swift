// Dev tool: sweep a simulated phone view across a group photo and report the count.
// usage: simulate <FaceEmbedder.mlpackage> <photo> <same> <different> [sweeps=2] [fps=10] [blur px=0] [minQuality] [record.json] [sheet.png]
import CoreImage
import CoreML
import Foundation
import HeadCountCore
import ImageIO

let a = CommandLine.arguments
func arg(_ i: Int, _ d: Double) -> Double { a.count > i ? Double(a[i])! : d }
var limits = FaceEngine.Limits()
limits.minQuality = Float(arg(8, Double(limits.minQuality)))
let engine = try FaceEngine(modelURL: try MLModel.compileModel(at: URL(fileURLWithPath: a[1])), limits: limits)
let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: a[2]) as CFURL, nil)!
let photo = CGImageSourceCreateImageAtIndex(source, 0, nil)!
if let scale = ProcessInfo.processInfo.environment["DIAG"].flatMap(Double.init) {
    let w = Int(Double(photo.width) * scale), h = Int(Double(photo.height) * scale)
    let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    c.interpolationQuality = .high
    c.draw(photo, in: CGRect(x: 0, y: 0, width: w, height: h))
    let r = try engine.analyze(c.makeImage()!)
    let vs = r.sightings.compactMap { $0.embedding }
    print("faces \(r.sightings.count) with vectors \(vs.count)")
    var sims: [Float] = []
    for i in 0..<vs.count { for j in (i+1)..<max(vs.count, i+1) { sims.append(zip(vs[i], vs[j]).reduce(0) { $0 + $1.0 * $1.1 }) } }
    sims.sort()
    if !sims.isEmpty { print("pairs \(sims.count) median \(sims[sims.count/2]) p90 \(sims[sims.count*9/10]) max \(sims.last!) above0.42: \(sims.filter { $0 >= 0.42 }.count) above0.32: \(sims.filter { $0 >= 0.32 }.count)") }
    exit(0)
}
struct LCG { var s: UInt64; mutating func next() -> Double { s = s &* 6364136223846793005 &+ 1442695040888963407; return Double(s >> 11) / Double(1 << 53) }
    mutating func gauss() -> Float { Float((-2 * log(max(next(), 1e-12))).squareRoot() * cos(2 * .pi * next())) } }
func unit(_ v: [Float]) -> [Float] { let n = v.reduce(0) { $0 + $1 * $1 }.squareRoot(); return v.map { $0 / n } }
var rng = LCG(s: 42)
var scripted: [(center: CGPoint, vector: [Float])] = []
if ProcessInfo.processInfo.environment["SCRIPTED"] != nil {
    // identities are located on IDPHOTO (the photo before padding); IDYOFF moves them down into the padded photo
    let env = ProcessInfo.processInfo.environment
    let idPhoto = env["IDPHOTO"].map { CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithURL(URL(fileURLWithPath: $0) as CFURL, nil)!, 0, nil)! } ?? photo
    let yoff = CGFloat(Double(env["IDYOFF"] ?? "0")!)
    let whole = try engine.analyze(idPhoto)
    let centers = whole.sightings.map { CGPoint(x: $0.box.midX * CGFloat(idPhoto.width), y: $0.box.midY * CGFloat(idPhoto.height) + yoff) }.sorted { $0.x < $1.x }
    var vectors = centers.map { _ in unit((0..<128).map { _ in rng.gauss() }) }
    // look-alike pairs: later person resembles an earlier one at 0.37, inside the app's "unsure" band (0.32 to 0.42)
    let pairs = (ProcessInfo.processInfo.environment["PAIRS"] ?? "").split(separator: ",").map { $0.split(separator: ":").map { Int($0)! } }
    for p in pairs { let a = vectors[p[0]], b = vectors[p[1]], k: Float = 0.37
        let dot = zip(a, b).reduce(Float(0)) { $0 + $1.0 * $1.1 }
        let orth = unit(zip(b, a).map { $0 - dot * $1 })
        vectors[p[1]] = unit(zip(a, orth).map { k * $0 + (1 - k * k).squareRoot() * $1 }) }
    scripted = zip(centers, vectors).map { ($0, $1) }
    print("scripted identities for \(scripted.count) people, x positions \(centers.map { Int($0.x) })")
}
var counter = HeadCounter(settings: .init(same: Float(a[3])!, different: Float(a[4])!))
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
    var result = try engine.analyze(shot)
    if !scripted.isEmpty {
        let view = PanPath.viewport(in: CGSize(width: photo.width, height: photo.height), at: t)
        for k in result.sightings.indices {
            let b = result.sightings[k].box
            let c = CGPoint(x: view.minX + b.midX * view.width, y: view.minY + b.midY * view.height)
            let near = scripted.min { hypot($0.center.x - c.x, $0.center.y - c.y) < hypot($1.center.x - c.x, $1.center.y - c.y) }!
            let far = hypot(near.center.x - c.x, near.center.y - c.y) > 60
            // a face cut by the frame edge is not identified, like a partly hidden face on a real scan
            let cut = b.minX < 0.01 || b.maxX > 0.99
            let v: [Float]? = (far || cut) ? nil : unit(near.vector.map { $0 + 0.02 * rng.gauss() })
            result.sightings[k] = Sighting(box: b, embedding: v)
        }
    }
    spent.append((ContinuousClock.now - start) / .milliseconds(1))
    recording.append(result.sightings)
    if i % 10 == 0 { let sz = result.sightings.map { Int($0.box.width * 1080) }; FileHandle.standardError.write("t=\(t) faces=\(result.sightings.count) withVec=\(result.sightings.filter { $0.embedding != nil }.count) widths=\(sz)\n".data(using: .utf8)!) }
    faces = max(faces, result.sightings.count)
    for a in counter.process(result.sightings, at: t).added { portraits[a.person] = result.portraits[a.sighting] }
}
if a.count > 9 { try JSONEncoder().encode(recording).write(to: URL(fileURLWithPath: a[9])) }
if a.count > 10 {
    writeContactSheet(counter.people.compactMap { p in p.ignored ? nil : portraits[p.id].map { (p.id, p.possibleDuplicateOf != nil, $0) } }, to: a[10])
}
spent.sort()
print("counted \(counter.confirmedCount), to check \(counter.unsure.count), max faces in one frame \(faces), frame ms median \(Int(spent[spent.count / 2])) p95 \(Int(spent[spent.count * 95 / 100]))")
