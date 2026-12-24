import AppKit
import CoreVideo

// MARK: - Our own mouse pointer for display capture
//
// ScreenCaptureKit can draw the cursor itself, but on virtual displays it sometimes drops it after
// a click until the next click. So for displays we hide its cursor and draw the pointer ourselves:
// position and shape are read on the main thread 60 times a second.

struct CursorSnapshot {
    var location = CGPoint.zero        // global, points, top-left origin (CG coordinates)
    var image: CGImage?
    var size = CGSize.zero             // points
    var hotSpot = CGPoint.zero         // points from the image's top-left
    var visible = true
    var seq: UInt64 = 0                // changes whenever anything above changes
}

final class CursorTracker {
    static let shared = CursorTracker()

    private let lock = NSLock()
    private var snap = CursorSnapshot()
    private var timer: Timer?
    private var users = 0
    private var lastImageCheck = 0.0
    private var lastImageKey = ""

    var snapshot: CursorSnapshot {
        lock.lock(); defer { lock.unlock() }
        return snap
    }

    func retain() {
        DispatchQueue.main.async {
            self.users += 1
            if self.timer == nil {
                self.tick()
                let t = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in self?.tick() }
                RunLoop.main.add(t, forMode: .common)
                self.timer = t
            }
        }
    }

    func release() {
        DispatchQueue.main.async {
            self.users = max(0, self.users - 1)
            if self.users == 0 { self.timer?.invalidate(); self.timer = nil }
        }
    }

    private func tick() {
        let ns = NSEvent.mouseLocation
        let primaryH = CGDisplayBounds(CGMainDisplayID()).height
        let loc = CGPoint(x: ns.x, y: primaryH - ns.y)
        let visible = true   // macOS no longer tells other apps whether the pointer is hidden

        var image: CGImage?
        var size = CGSize.zero
        var hot = CGPoint.zero
        var imageChanged = false
        let now = CACurrentMediaTime()
        lock.lock()
        let cur = snap
        lock.unlock()
        if now - lastImageCheck > 0.1 || cur.image == nil {
            lastImageCheck = now
            let c = NSCursor.currentSystem ?? NSCursor.arrow
            size = c.image.size
            hot = c.hotSpot
            let key = "\(size.width)x\(size.height)@\(hot.x),\(hot.y)#\(c.image.hash)"
            if key != lastImageKey || cur.image == nil {
                lastImageKey = key
                var r = CGRect(origin: .zero, size: size)
                image = c.image.cgImage(forProposedRect: &r, context: nil, hints: nil)
                imageChanged = true
            }
        }
        lock.lock()
        var changed = imageChanged
        if snap.location != loc || snap.visible != visible { changed = true }
        snap.location = loc
        snap.visible = visible
        if imageChanged {
            snap.image = image
            snap.size = size
            snap.hotSpot = hot
        }
        if changed { snap.seq &+= 1 }
        lock.unlock()
    }
}

/// Copies a frame into a buffer of our own (IOSurface-backed, so Syphon still shares it on the GPU)
/// and draws the pointer on top.
final class CursorCompositor {
    private var pool: CVPixelBufferPool?
    private var poolW = 0, poolH = 0

    func compose(_ src: CVPixelBuffer, cursor: CursorSnapshot, displayBounds: CGRect, sourceRect: CGRect) -> CVPixelBuffer? {
        let w = CVPixelBufferGetWidth(src), h = CVPixelBufferGetHeight(src)
        if pool == nil || poolW != w || poolH != h {
            let attrs: [CFString: Any] = [
                kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey: w,
                kCVPixelBufferHeightKey: h,
                kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
            ]
            var p: CVPixelBufferPool?
            CVPixelBufferPoolCreate(nil, [kCVPixelBufferPoolMinimumBufferCountKey: 4] as CFDictionary, attrs as CFDictionary, &p)
            pool = p
            poolW = w
            poolH = h
        }
        guard let pool else { return nil }
        var outOpt: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &outOpt)
        guard let out = outOpt else { return nil }

        CVPixelBufferLockBaseAddress(src, .readOnly)
        CVPixelBufferLockBaseAddress(out, [])
        defer {
            CVPixelBufferUnlockBaseAddress(out, [])
            CVPixelBufferUnlockBaseAddress(src, .readOnly)
        }
        guard let s = CVPixelBufferGetBaseAddress(src), let d = CVPixelBufferGetBaseAddress(out) else { return nil }
        let ss = CVPixelBufferGetBytesPerRow(src), ds = CVPixelBufferGetBytesPerRow(out)
        if ss == ds {
            memcpy(d, s, ss * h)
        } else {
            for y in 0..<h { memcpy(d + y * ds, s + y * ss, min(ss, ds)) }
        }

        guard cursor.visible, let img = cursor.image, sourceRect.width > 0,
              let ctx = CGContext(data: d, width: w, height: h, bitsPerComponent: 8, bytesPerRow: ds,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return out }
        let k = CGFloat(w) / sourceRect.width                      // pixels per point
        let lx = cursor.location.x - displayBounds.minX - sourceRect.minX
        let ly = cursor.location.y - displayBounds.minY - sourceRect.minY
        let rect = CGRect(x: (lx - cursor.hotSpot.x) * k,
                          y: CGFloat(h) - (ly - cursor.hotSpot.y) * k - cursor.size.height * k,
                          width: cursor.size.width * k, height: cursor.size.height * k)
        if rect.intersects(CGRect(x: 0, y: 0, width: w, height: h)) {
            ctx.interpolationQuality = .high
            ctx.draw(img, in: rect)
        }
        return out
    }
}
