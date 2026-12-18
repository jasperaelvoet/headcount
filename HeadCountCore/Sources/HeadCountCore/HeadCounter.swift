import CoreGraphics
import Foundation

/// One face found in one camera frame.
public struct Sighting: Sendable, Codable {
    /// Normalised box, origin top-left.
    public var box: CGRect
    /// Unit-length identity vector. nil when the face is too small, blurred or turned away to identify.
    public var embedding: [Float]?
    /// How sure the model is of this face: sharp, large, frontal faces score higher. Used to pick a person's best looks.
    public var quality: Float?
    public init(box: CGRect, embedding: [Float]?, quality: Float? = nil) {
        self.box = box
        self.embedding = embedding
        self.quality = quality
    }
}

public struct Person: Identifiable, Sendable, Equatable {
    public let id: Int
    /// What this person looks like. Usually one entry; more after two entries turned out to be one person.
    var aspects: [Aspect]
    /// Set when this might be someone already counted. The teacher decides.
    public var possibleDuplicateOf: Int?
    /// Removed by the teacher (the driver, a poster). Remembered so the next sweep does not count them again.
    public var ignored = false
    /// Flagged because they look exactly like somebody in the same frame (a reflection, a twin).
    var lookalike = false

    /// One appearance of a face: the average of every visit that matched it.
    struct Aspect: Sendable, Equatable {
        /// Best looks of each visit, by track.
        var visits: [Int: [Float]]
        var centroid: [Float]
        init(visit: Int, _ template: [Float]) { visits = [visit: template]; centroid = template }
        mutating func set(_ template: [Float], visit: Int) {
            visits[visit] = template
            centroid = HeadCounter.mean(Array(visits.values))
        }
    }

    var centroid: [Float] { aspects.count == 1 ? aspects[0].centroid : HeadCounter.mean(aspects.map(\.centroid)) }
}

/// Turns a stream of face sightings into a count of distinct people.
///
/// A double-counted child can hide a missing one, so overcounting is the dangerous error: anyone who is
/// not clearly new is kept out of `confirmedCount` and flagged for a human instead.
///
/// Faces filmed in one scan share a lot that has nothing to do with who they are: the camera, the light, the blur,
/// and a class of children of one age. That shared part makes strangers look alike. So every comparison is made
/// after subtracting the average face of this scan, which is learned as people come into view.
public struct HeadCounter: Sendable {
    public struct Settings: Sendable {
        /// At or above: same person.
        public var same: Float
        /// Below: definitely someone new. Between the two is "unsure".
        public var different: Float
        /// Good looks needed before deciding who a face is.
        public var minLooks = 3
        /// Looks after which an unclear face is handed to the teacher.
        public var maxLooks = 10
        /// A face is judged by the average of this many of its best looks.
        public var templateLooks = 5
        /// Seconds a track survives without being detected.
        public var trackTimeout = 0.7
        /// The model's average face over many strangers: where the scan's own average starts from.
        public var centre: [Float] = []
        /// How many people the scan must have seen before its own average outweighs `centre`.
        public var centreWeight: Float = 4
        /// Off: compare against `centre` only, whoever is in the scan.
        public var learnsCentre = true
        public init(same: Float, different: Float) { self.same = same; self.different = different }
    }

    public enum Status: Sendable, Equatable { case looking, counted(Int), unsure(Int), ignored }
    public struct Outcome: Sendable {
        /// One status per input sighting, same order.
        public var statuses: [Status]
        /// People added by this frame: person id and index of the sighting that shows them.
        public var added: [(person: Int, sighting: Int)]
    }

    struct Track {
        let serial: Int
        var box: CGRect
        var lastSeen: Double
        /// Best looks so far, best first.
        var looks: [(e: [Float], quality: Float)] = []
        var template: [Float] = []
        /// Identifiable looks seen in total.
        var seen = 0
        var person: Int?
    }

    /// Who contributes to the scan's average face.
    private enum Source: Hashable { case person(Int), track(Int) }

    public let settings: Settings
    public private(set) var people: [Person] = []
    var tracks: [Track] = []
    /// Pairs seen in the same frame, so they cannot be one person.
    private var seenTogether: Set<[Int]> = []
    private var nextID = 1
    private var nextTrack = 1
    /// Entries that turned out to be someone already counted, and who they became.
    public private(set) var mergedInto: [Int: Int] = [:]
    private var shares: [Source: [Float]] = [:]
    private var total: [Float] = []

    public init(settings: Settings) { self.settings = settings }

    public var confirmedCount: Int { counted.count }
    public var counted: [Person] { people.filter { $0.possibleDuplicateOf == nil && !$0.ignored } }
    public var unsure: [Person] { people.filter { $0.possibleDuplicateOf != nil && !$0.ignored } }

    public mutating func process(_ sightings: [Sighting], at time: Double) -> Outcome {
        tracks.removeAll { time - $0.lastSeen > settings.trackTimeout }
        average()
        let trackOf = associate(sightings, at: time)
        for (s, t) in trackOf.enumerated() {
            guard let e = sightings[s].embedding else { continue }
            let quality = sightings[s].quality ?? 1
            let at = tracks[t].looks.firstIndex { $0.quality < quality } ?? tracks[t].looks.count
            tracks[t].looks.insert((e, quality), at: at)
            if tracks[t].looks.count > settings.maxLooks { tracks[t].looks.removeLast() }
            tracks[t].template = Self.mean(tracks[t].looks.prefix(settings.templateLooks).map(\.e))
            tracks[t].seen += 1
            if let p = tracks[t].person { learn(tracks[t], for: p) }
        }
        average()

        // Everyone already recognised in this frame is off-limits as a match for the other faces in it.
        var present = Set(trackOf.compactMap { tracks[$0].person })
        var added: [(person: Int, sighting: Int)] = []
        for (s, t) in trackOf.enumerated() where tracks[t].person == nil {
            guard sightings[s].embedding != nil, tracks[t].seen >= settings.minLooks else { continue }
            let track = tracks[t]
            let best = bestMatch(track, excluding: present)
            let look = best.map(\.score) ?? -1
            if let best, look >= settings.same {
                tracks[t].person = best.id
                learn(track, for: best.id)
            } else if look < settings.different {
                // Looks exactly like someone in the same frame: a window reflection, or twins. Ask.
                let twin = bestMatch(track, excluding: [])
                let mirrored = twin.flatMap { $0.score >= settings.same ? $0.id : nil }
                tracks[t].person = add(track, duplicateOf: mirrored, lookalike: mirrored != nil)
                added.append((tracks[t].person!, s))
            } else if track.seen >= settings.maxLooks {
                tracks[t].person = add(track, duplicateOf: best!.id, lookalike: false)
                added.append((tracks[t].person!, s))
            }
            if let p = tracks[t].person {
                present.insert(p)
                average()
            }
        }

        let ids = present.sorted()
        for (i, a) in ids.enumerated() { for b in ids[(i + 1)...] { seenTogether.insert([a, b]) } }
        settleFlags()
        mergeObviousDuplicates()

        let statuses = trackOf.map { t -> Status in
            guard let p = tracks[t].person, let person = people.first(where: { $0.id == p }) else { return .looking }
            if person.ignored { return .ignored }
            return person.possibleDuplicateOf == nil ? .counted(p) : .unsure(p)
        }
        added.removeAll { a in !people.contains { $0.id == a.person } }
        return Outcome(statuses: statuses, added: added)
    }

    // MARK: Teacher corrections

    /// "Yes, this is a different person."
    public mutating func confirm(_ id: Int) {
        guard let i = people.firstIndex(where: { $0.id == id }) else { return }
        if let other = people[i].possibleDuplicateOf { seenTogether.insert([id, other].sorted()) }
        people[i].possibleDuplicateOf = nil
        people[i].lookalike = false
    }

    /// Not somebody to count (a poster, the driver, a duplicate).
    public mutating func remove(_ id: Int) {
        guard let i = people.firstIndex(where: { $0.id == id }) else { return }
        people[i].ignored = true
        people[i].possibleDuplicateOf = nil
    }

    /// "Same person as `other`." Keeps what was learned so they are recognised next time.
    public mutating func merge(_ id: Int, into other: Int) {
        guard id != other, let from = people.first(where: { $0.id == id }),
              let i = people.firstIndex(where: { $0.id == other }) else { return }
        people[i].aspects += from.aspects  // What a teacher confirms is never thrown away.
        for t in tracks.indices where tracks[t].person == id { tracks[t].person = other }
        for p in people.indices where people[p].possibleDuplicateOf == id {
            people[p].possibleDuplicateOf = people[p].id == other ? nil : other
        }
        people.removeAll { $0.id == id }
        mergedInto[id] = other
        seenTogether = Set(seenTogether.compactMap { pair in
            let m = Set(pair.map { $0 == id ? other : $0 }).sorted()
            return m.count == 2 ? m : nil
        })
    }

    // MARK: Internals

    /// The average face of this scan, so far: one share per person and per face still being looked at.
    private mutating func average() {
        shares.removeAll(keepingCapacity: true)
        for p in people { shares[.person(p.id)] = p.centroid }
        for t in tracks where t.person == nil && !t.template.isEmpty { shares[.track(t.serial)] = t.template }
        let size = shares.values.first?.count ?? settings.centre.count
        total = [Float](repeating: 0, count: size)
        for (i, c) in settings.centre.prefix(size).enumerated() { total[i] = c * settings.centreWeight }
        for v in shares.values { for i in 0..<min(size, v.count) { total[i] += v[i] } }
    }

    /// The average without the two faces being compared, so that it cannot push them apart.
    private func centre(without sources: [Source]) -> [Float] {
        guard settings.learnsCentre else { return settings.centre }
        var sum = total
        var count = settings.centreWeight + Float(shares.count)
        for s in Set(sources) {
            guard let v = shares[s] else { continue }
            for i in 0..<min(sum.count, v.count) { sum[i] -= v[i] }
            count -= 1
        }
        guard count > 0.5 else { return [Float](repeating: 0, count: sum.count) }
        return sum.map { $0 / count }
    }

    /// Cosine similarity after taking `centre` away from both.
    static func similarity(_ a: [Float], _ b: [Float], centre c: [Float]) -> Float {
        var ab: Float = 0, aa: Float = 0, bb: Float = 0
        for i in 0..<min(a.count, b.count) {
            let m = i < c.count ? c[i] : 0
            let x = a[i] - m, y = b[i] - m
            ab += x * y; aa += x * x; bb += y * y
        }
        return ab / max((aa * bb).squareRoot(), 1e-6)
    }

    private func source(_ track: Track) -> Source { track.person.map { .person($0) } ?? .track(track.serial) }

    private mutating func associate(_ sightings: [Sighting], at time: Double) -> [Int] {
        var pairs: [(s: Int, t: Int, score: CGFloat)] = []
        for (t, track) in tracks.enumerated() {
            let centre = centre(without: [source(track)])
            for (s, sighting) in sightings.enumerated() {
                let a = sighting.box, b = track.box
                // While panning, a face can move more than its own width between frames, so overlap is not enough.
                let reach = max(b.width, b.height, a.width, a.height) * 1.5
                let distance = hypot(a.midX - b.midX, a.midY - b.midY)
                let ratio = a.height / max(b.height, 1e-6)
                guard distance < reach, ratio > 0.5, ratio < 2 else { continue }
                var score = 1 - distance / reach
                if let e = sighting.embedding, !track.template.isEmpty {
                    let same = Self.similarity(e, track.template, centre: centre)
                    // Neighbours sit close together; never let a track slide from one child to the next.
                    if same < settings.different { continue }
                    score += CGFloat(same)
                }
                pairs.append((s, t, score))
            }
        }
        var result = [Int](repeating: -1, count: sightings.count)
        var used = Set<Int>()
        for p in pairs.sorted(by: { $0.score > $1.score }) where result[p.s] < 0 && !used.contains(p.t) {
            result[p.s] = p.t
            used.insert(p.t)
        }
        for s in sightings.indices {
            if result[s] < 0 {
                tracks.append(Track(serial: nextTrack, box: sightings[s].box, lastSeen: time))
                nextTrack += 1
                result[s] = tracks.count - 1
            } else {
                tracks[result[s]].box = sightings[s].box
                tracks[result[s]].lastSeen = time
            }
        }
        return result
    }

    /// How much a face looks like a person, and which of the person's aspects it matched.
    private func score(_ track: Track, _ p: Person) -> (score: Float, aspect: Int) {
        let centre = centre(without: [source(track), .person(p.id)])
        var best: (score: Float, aspect: Int) = (-1, 0)
        for (i, a) in p.aspects.enumerated() {
            let s = Self.similarity(track.template, a.centroid, centre: centre)
            if s > best.score { best = (s, i) }
        }
        return best
    }

    private func bestMatch(_ track: Track, excluding: Set<Int>) -> (id: Int, score: Float)? {
        let all = people.filter { !excluding.contains($0.id) }.map { (id: $0.id, score: score(track, $0).score, ignored: $0.ignored) }
        // A removed entry may be a duplicate of someone who is still counted, so counted people get first claim.
        let counted = all.filter { !$0.ignored }.max { $0.score < $1.score }
        let best = counted.map { $0.score >= settings.same } == true ? counted : all.max { $0.score < $1.score }
        return best.map { ($0.id, $0.score) }
    }

    private mutating func add(_ track: Track, duplicateOf: Int?, lookalike: Bool) -> Int {
        defer { nextID += 1 }
        people.append(Person(id: nextID, aspects: [.init(visit: track.serial, track.template)],
                             possibleDuplicateOf: duplicateOf, lookalike: lookalike))
        return nextID
    }

    /// Fold this visit's best looks into what is known of the person.
    private mutating func learn(_ track: Track, for id: Int) {
        guard let i = people.firstIndex(where: { $0.id == id }), !track.template.isEmpty else { return }
        if let a = people[i].aspects.firstIndex(where: { $0.visits[track.serial] != nil }) {
            people[i].aspects[a].set(track.template, visit: track.serial)
            return
        }
        people[i].aspects[score(track, people[i]).aspect].set(track.template, visit: track.serial)
    }

    /// Two people in one frame cannot be one person, so a "might be the same" between them answers itself.
    private mutating func settleFlags() {
        for i in people.indices {
            guard let other = people[i].possibleDuplicateOf, !people[i].lookalike, !people[i].ignored,
                  seenTogether.contains([people[i].id, other].sorted()) else { continue }
            people[i].possibleDuplicateOf = nil
        }
    }

    /// More angles can reveal that two entries were one person all along.
    private mutating func mergeObviousDuplicates() {
        for a in people where !a.ignored {
            for b in people where !b.ignored && a.id < b.id && !seenTogether.contains([a.id, b.id]) {
                let centre = centre(without: [.person(a.id), .person(b.id)])
                if Self.similarity(a.centroid, b.centroid, centre: centre) >= settings.same {
                    merge(b.id, into: a.id)
                    average()
                    return
                }
            }
        }
    }

    static func mean(_ v: [[Float]]) -> [Float] {
        guard var sum = v.first else { return [] }
        for e in v.dropFirst() { for i in sum.indices { sum[i] += e[i] } }
        let n = max(sum.reduce(0) { $0 + $1 * $1 }.squareRoot(), 1e-6)
        return sum.map { $0 / n }
    }
}
