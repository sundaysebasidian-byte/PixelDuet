import AppKit
import CoreGraphics
import CoreFoundation
import CryptoKit

@main enum PixelColorRelabelProbe {
    @MainActor static func main() {
        _ = NSApplication.shared
        let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
        let p3 = CGColorSpace(name: CGColorSpace.displayP3)!
        let equivalentP3 = CGColorSpace(name: CGColorSpace.displayP3)!
        let linear = CGColorSpace(name: CGColorSpace.linearSRGB)!
        let gray = CGColorSpace(name: CGColorSpace.genericGrayGamma2_2)!
        func pixels(_ i: UInt8) -> CGImage {
            let data = Data((0..<64 * 56 * 4).map { j in
                j % 4 == 3 ? 255 : UInt8(truncatingIfNeeded: j * 19 + Int(i))
            })
            let provider = CGDataProvider(data: data as CFData)!
            return CGImage(width: 64, height: 56, bitsPerComponent: 8,
                           bitsPerPixel: 32, bytesPerRow: 256, space: rgb,
                           bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
                           provider: provider, decode: nil, shouldInterpolate: false,
                           intent: .defaultIntent)!
        }
        func digest(_ image: CGImage) -> SHA256.Digest {
            SHA256.hash(data: image.dataProvider!.data! as Data)
        }
        func exact(_ actual: CGImage, _ expected: CGImage) {
            precondition(actual.width == expected.width && actual.height == expected.height)
            precondition(actual.bitsPerComponent == expected.bitsPerComponent)
            precondition(actual.bitsPerPixel == expected.bitsPerPixel)
            precondition(actual.bytesPerRow == expected.bytesPerRow && actual.alphaInfo == expected.alphaInfo)
            precondition(actual.bitmapInfo == expected.bitmapInfo)
            precondition(actual.renderingIntent == expected.renderingIntent)
            precondition(digest(actual) == digest(expected))
            switch (actual.colorSpace, expected.colorSpace) {
            case let (a?, b?): precondition(CFEqual(a, b))
            case (nil, nil): break
            default: preconditionFailure("profile mismatch")
            }
        }
        let frames = (0..<6).map { pixels(UInt8($0)) }
        var c = PixelColorRelabelCache(), independent = PixelColorRelabelCache()
        var old: [CGImage] = []
        for image in frames.prefix(4) {
            let expected = image.copy(colorSpace: p3) ?? image
            let got = c.image(image, destination: p3)
            exact(got, expected)
            old.append(got)
        }
        for j in 0..<4 {
            precondition(c.image(frames[j], destination: equivalentP3) === old[j])
        }
        // Promote slot 0, evict slot 1 with the fifth image, retain other identities.
        precondition(c.image(frames[0], destination: p3) === old[0])
        _ = c.image(frames[4], destination: p3)
        precondition(c.image(frames[0], destination: p3) === old[0])
        precondition(c.image(frames[2], destination: p3) === old[2])
        let evicted = c.image(frames[1], destination: p3)
        exact(evicted, frames[1].copy(colorSpace: p3) ?? frames[1])
        precondition(evicted !== old[1], "fifth distinct image must evict least recently used")
        let independentFirst = independent.image(frames[0], destination: p3)
        c.reset()
        let fresh = c.image(frames[0], destination: p3)
        exact(fresh, frames[0].copy(colorSpace: p3) ?? frames[0])
        precondition(fresh !== old[0])
        precondition(independent.image(frames[0], destination: p3) === independentFirst)
        // Profile changes, nil destination, and incompatible profile: old relabel semantics.
        for destination in [linear, gray, rgb, p3] {
            for frame in frames {
                let direct = frame.copy(colorSpace: destination) ?? frame
                let actual = c.image(frame, destination: destination)
                exact(actual, direct)
                exact(c.image(frame, destination: destination), direct)
            }
        }
        precondition(c.image(frames[0], destination: nil) === frames[0])
        exact(c.image(frames[0], destination: p3), frames[0].copy(colorSpace: p3) ?? frames[0])
        let sameBytesDifferentIdentity = pixels(0)
        precondition(frames[0] !== sameBytesDifferentIdentity)
        exact(c.image(sameBytesDifferentIdentity, destination: p3), sameBytesDifferentIdentity.copy(colorSpace: p3) ?? sameBytesDifferentIdentity)
        // Component diagnostic only: compare identical work and order, alternating pairs.
        let count = 16_000
        func time(cached: Bool) -> (UInt64, Int) {
            var sink = 0
            let start = DispatchTime.now().uptimeNanoseconds
            for i in 0..<count {
                let f = frames[i & 3]
                let image = cached ? c.image(f, destination: p3) : (f.copy(colorSpace: p3) ?? f)
                sink += image.bytesPerRow
            }
            return (DispatchTime.now().uptimeNanoseconds - start, sink)
        }
        _ = time(cached: true)
        var before: [UInt64] = [], after: [UInt64] = []
        for i in 0..<7 {
            let first = time(cached: i % 2 != 0), second = time(cached: i % 2 == 0)
            precondition(first.1 == second.1)
            before.append(i % 2 == 0 ? first.0 : second.0)
            after.append(i % 2 == 0 ? second.0 : first.0)
        }
        print("COLOR_RELABEL_COMPONENT_ONLY before_ns=\(before) after_ns=\(after) frames=\(count)")
        print("COLOR_RELABEL_IDENTITY_PROFILE_LRU_RESET_BYTES=PASS")
    }
}
