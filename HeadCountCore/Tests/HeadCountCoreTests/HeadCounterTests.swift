import CoreGraphics
import Testing
@testable import HeadCountCore

private let settings = HeadCounter.Settings(same: 0.5, different: 0.3)

/// Person n is the nth axis of a 32-d space.
private func face(_ n: Int, blend: (Int, Float)? = nil) -> [Float] {
    var v = [Float](repeating: 0, count: 32)
    v[n] = 1
    if let (other, similarity) = blend { v[n] = (1 - similarity * similarity).squareRoot(); v[other] = similarity }
    return v
}
private func at(_ x: Double, _ e: [Float]?) -> Sighting {
    Sighting(box: CGRect(x: x, y: 0.4, width: 0.1, height: 0.1), embedding: e)
}
private func show(_ c: inout HeadCounter, _ s: [Sighting], from t: Double, frames: Int = 12) {
    for i in 0..<frames { _ = c.process(s, at: t + Double(i) * 0.1) }
}

@Test func countsEachPersonOnce() {
    var c = HeadCounter(settings: settings)
    show(&c, [at(0.1, face(0)), at(0.4, face(1)), at(0.7, face(2))], from: 0)
    #expect(c.confirmedCount == 3)
}

@Test func returningPersonIsNotCountedAgain() {
    var c = HeadCounter(settings: settings)
    show(&c, [at(0.1, face(0))], from: 0)
    show(&c, [at(0.1, face(1))], from: 10)
    show(&c, [at(0.8, face(0))], from: 20)
    #expect(c.confirmedCount == 2)
}

@Test func aGlimpseIsNotCounted() {
    var c = HeadCounter(settings: settings)
    show(&c, [at(0.1, face(0))], from: 0, frames: 2)
    show(&c, [at(0.5, nil)], from: 10)
    #expect(c.people.isEmpty)
}

@Test func unclearFaceIsFlaggedNotCounted() {
    var c = HeadCounter(settings: settings)
    show(&c, [at(0.1, face(0))], from: 0)
    show(&c, [at(0.1, face(1, blend: (0, 0.4)))], from: 10)
    #expect(c.confirmedCount == 1)
    #expect(c.unsure.map(\.possibleDuplicateOf) == [1])
    c.confirm(c.unsure[0].id)
    #expect(c.confirmedCount == 2)
}

@Test func lookalikesInOneFrameAreFlaggedNotMerged() {
    var c = HeadCounter(settings: settings)
    show(&c, [at(0.1, face(0)), at(0.7, face(1, blend: (0, 0.9)))], from: 0)
    #expect(c.people.count == 2)
    #expect(c.confirmedCount == 1)
}

@Test func trackDoesNotSlideToNeighbour() {
    var c = HeadCounter(settings: settings)
    show(&c, [at(0.40, face(0))], from: 0, frames: 5)
    show(&c, [at(0.45, face(1))], from: 0.5, frames: 5)
    #expect(c.confirmedCount == 2)
}

@Test func mergeKeepsLearnedLooks() {
    var c = HeadCounter(settings: settings)
    show(&c, [at(0.1, face(0)), at(0.6, face(1))], from: 0)
    c.merge(2, into: 1)
    show(&c, [at(0.6, face(1))], from: 10)
    #expect(c.confirmedCount == 1)
}

@Test func mergeKeepsLooksEvenWhenGalleryIsFull() {
    var c = HeadCounter(settings: settings)
    // Twelve distinct angles that all resemble person 0.
    for n in 1...14 { show(&c, [at(0.1, face(n, blend: (0, 0.75)))], from: Double(n) * 10) }
    show(&c, [at(0.1, face(20))], from: 500)
    #expect(c.confirmedCount == 2)
    let new = c.counted.last!.id
    c.merge(new, into: 1)
    show(&c, [at(0.1, face(20))], from: 600)
    #expect(c.confirmedCount == 1)
}

@Test func removedPersonIsNotCountedOnTheNextSweep() {
    var c = HeadCounter(settings: settings)
    show(&c, [at(0.1, face(0)), at(0.6, face(1))], from: 0)
    c.remove(2)
    #expect(c.confirmedCount == 1)
    show(&c, [at(0.6, face(1))], from: 20)
    #expect(c.confirmedCount == 1)
    #expect(c.unsure.isEmpty)
    #expect(c.process([at(0.6, face(1))], at: 21.2).statuses == [.ignored])
}

@Test func removingADuplicateDoesNotBlockTheOriginal() {
    var c = HeadCounter(settings: settings)
    show(&c, [at(0.1, face(0)), at(0.7, face(1, blend: (0, 0.9)))], from: 0)
    c.confirm(2)
    c.remove(2)
    show(&c, [at(0.4, face(0))], from: 20)
    #expect(c.process([at(0.4, face(0))], at: 21.2).statuses == [.counted(1)])
    #expect(c.confirmedCount == 1)
}

@Test func someoneLikeARemovedPersonIsAskedAbout() {
    var c = HeadCounter(settings: settings)
    show(&c, [at(0.1, face(0))], from: 0)
    c.remove(1)
    show(&c, [at(0.1, face(1, blend: (0, 0.4)))], from: 10)
    #expect(c.unsure.map(\.possibleDuplicateOf) == [1])
    c.merge(c.unsure[0].id, into: 1)
    #expect(c.confirmedCount == 0)
    #expect(c.unsure.isEmpty)
}

// MARK: A class of look-alikes

/// A face that shares most of what it is with everyone else in the scan: the camera, the light, the age of the class.
private func classmate(_ n: Int) -> [Float] {
    var v = [Float](repeating: 0, count: 32)
    v[31] = 0.65
    v[n] = (1 - 0.65 * 0.65).squareRoot()
    return v
}

@Test func classmatesWhoLookAlikeAreToldApart() {
    var learning = settings
    learning.centreWeight = 1
    var fixed = learning
    fixed.learnsCentre = false
    for (s, flagged) in [(learning, 0), (fixed, 3)] {
        var c = HeadCounter(settings: s)
        // Six in view together teach the counter what this class has in common.
        show(&c, (0..<6).map { at(0.05 + Double($0) * 0.16, classmate($0)) }, from: 0)
        for n in 6..<9 { show(&c, [at(0.5, classmate(n))], from: Double(n) * 10) }
        #expect(c.confirmedCount == 9 - flagged)
        #expect(c.unsure.count == flagged)
    }
}

@Test func aLookAlikeClassmateIsStillRecognisedOnTheWayBack() {
    var s = settings
    s.centreWeight = 1
    var c = HeadCounter(settings: s)
    show(&c, (0..<6).map { at(0.05 + Double($0) * 0.16, classmate($0)) }, from: 0)
    for n in 0..<6 { show(&c, [at(0.5, classmate(n))], from: 10 + Double(n) * 10) }
    #expect(c.confirmedCount == 6)
    #expect(c.unsure.isEmpty)
}

@Test func twoPeopleInOneFrameSettleTheirOwnQuestion() {
    var c = HeadCounter(settings: settings)
    show(&c, [at(0.1, face(0))], from: 0)
    show(&c, [at(0.1, face(1, blend: (0, 0.4)))], from: 10)
    #expect(c.unsure.count == 1)
    // Both in view at once: they cannot be one person.
    show(&c, [at(0.1, face(0)), at(0.7, face(1, blend: (0, 0.4)))], from: 20)
    #expect(c.confirmedCount == 2)
    #expect(c.unsure.isEmpty)
}

@Test func aReflectionSeenTogetherStaysAQuestion() {
    var c = HeadCounter(settings: settings)
    show(&c, [at(0.1, face(0)), at(0.7, face(1, blend: (0, 0.9)))], from: 0)
    show(&c, [at(0.1, face(0)), at(0.7, face(1, blend: (0, 0.9)))], from: 10)
    #expect(c.confirmedCount == 1)
    #expect(c.unsure.count == 1)
}

@Test func aPersonIsJudgedByTheirBestLooks() {
    var c = HeadCounter(settings: settings)
    show(&c, [at(0.1, face(0))], from: 0)
    // Mostly smeared frames that resemble person 0, and a few sharp ones that show who it really is.
    for i in 0..<12 {
        let sharp = i % 4 == 0
        let look = Sighting(box: CGRect(x: 0.6, y: 0.4, width: 0.1, height: 0.1),
                            embedding: sharp ? face(1) : face(1, blend: (0, 0.6)), quality: sharp ? 12 : 9)
        _ = c.process([look], at: 10 + Double(i) * 0.1)
    }
    #expect(c.confirmedCount == 2)
}
