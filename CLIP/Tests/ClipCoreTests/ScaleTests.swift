@testable import ClipCore
import Foundation
import Testing

@Suite struct ScaleTests {
    @Test func thousandsOfItems() throws {
        let store = try Store(directory: folder())
        try store.setLimits(Limits(items: 3000))
        for i in 0..<3000 { try store.add(clip("Item \(i) " + String(repeating: "lorem ipsum \(i % 7) ", count: 30))) }
        func time(_ body: () throws -> Int) rethrows -> (Int, Double) { let t = Date(); let n = try body(); return (n, -t.timeIntervalSinceNow * 1000) }
        let (all, list) = try time { try store.entries().count }, (some, search) = try time { try store.entries(matching: "ipsum 2999").count }
        #expect(all == 3000 && some == 1)
        print("3,000 items: list \(Int(list)) ms, search \(Int(search)) ms")
        #expect(list < 500 && search < 500)
    }

    @Test func aVeryLargePicture() throws {
        let store = try Store(directory: folder()), data = page(8000, 6000)
        let t = Date()
        try store.add(picture(data))
        print("48 megapixels kept in \(Int(-t.timeIntervalSinceNow * 1000)) ms")
        let e = try store.entries()[0]
        #expect(e.width == 8000 && e.height == 6000)
        #expect(try store.picture(e.id) == data)
    }
}
