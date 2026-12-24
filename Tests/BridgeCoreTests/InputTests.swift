import Foundation
import Testing
@testable import BridgeCore

@Suite struct InputTests {
    @Test func parsesEncodedLink() throws {
        let u = try BridgeLink.parse("bambustudioopen://https%3A%2F%2Fmakerworld.bblmw.com%2Fa%2Fb.3mf%3Fkey%3D1%26name%3DMy%2520Box.3mf")
        #expect(u.absoluteString == "https://makerworld.bblmw.com/a/b.3mf?key=1&name=My%20Box.3mf")
    }
    @Test func parsesOpenFileAndPlainLinks() throws {
        #expect(try BridgeLink.parse("bambustudio://open?file=https%3A%2F%2Fmakerworld.com%2Fx.3mf").host == "makerworld.com")
        #expect(try BridgeLink.parse("bambustudioopen://https://makerworld.com/x.3mf?sig=a%2Fb").absoluteString == "https://makerworld.com/x.3mf?sig=a%2Fb")
        #expect(try BridgeLink.parse("bambustudioopen://https//makerworld.com/x.3mf").host == "makerworld.com")
    }
    @Test(arguments: ["bambustudioopen://", "bambustudioopen://http%3A%2F%2Fmakerworld.com%2Fx", "bambustudioopen://file%3A%2F%2F%2Fetc%2Fpasswd", "https://makerworld.com/x"])
    func rejectsBadLinks(_ link: String) { #expect(throws: BridgeError.self) { try BridgeLink.parse(link) } }

    @Test func trustsOnlyMakerWorldHosts() {
        #expect(BridgeLink.isTrusted(URL(string: "https://makerworld.bblmw.com/x")!))
        #expect(!BridgeLink.isTrusted(URL(string: "https://evilmakerworld.com/x")!))
        #expect(!BridgeLink.isTrusted(URL(string: "https://makerworld.com.evil.io/x")!))
        #expect(!BridgeLink.isTrusted(URL(string: "http://makerworld.com/x")!))
    }
    @Test func cleansFileNames() {
        #expect(BridgeLink.safeName("../../a/b.3mf") == "a b")
        #expect(BridgeLink.safeName("..") == "MakerWorld model")
    }
    @Test func zipRoundTrip() throws {
        let w = ZipWriter(), big = Data(String(repeating: "hello ", count: 50_000).utf8)
        try w.add(name: "a/b.txt", data: big); try w.add(name: "empty", data: Data())
        let r = try ZipReader(data: w.finish())
        #expect(try r.read("/a/b.txt") == big)
        #expect(try r.read("empty") == Data())
        #expect(try r.read("none") == nil)
    }
    @Test func rejectsDamagedOrHugeFiles() throws {
        let w = ZipWriter(); try w.add(name: "a", data: Data(count: 100_000))
        let good = w.finish()
        #expect(throws: BridgeError.self) { try ZipReader(data: good.prefix(good.count / 2)) }
        #expect(throws: BridgeError.self) { try ZipReader(data: Data("<!DOCTYPE html><html>Sign in</html>".utf8)) }
        #expect(throws: BridgeError.self) { try ZipReader(data: good, maxUnpacked: 1000).read("a") }
    }
    @Test func scansXML() throws {
        var log: [String] = []
        try XMLScanner.scan(Data("<?xml version='1.0'?><a k=\"1 &lt; 2 > &#65;\" n='2.5'><!-- <x> --><b/>t&amp;u</a>".utf8),
            start: { log.append($0.name + (($0.attr("k") ?? "")) + "\($0.double("n") ?? 0)") }, end: { log.append("/" + $0) }, text: { log.append($0) })
        #expect(log == ["a1 < 2 > A2.5", "b0.0", "/b", "t&u", "/a"])
        #expect(throws: BridgeError.self) { try XMLScanner.scan(Data("<!DOCTYPE a><a/>".utf8), start: { _ in }) }
        #expect(throws: BridgeError.self) { try XMLScanner.scan(Data("<a k=\"".utf8), start: { _ in }) }
    }
}
