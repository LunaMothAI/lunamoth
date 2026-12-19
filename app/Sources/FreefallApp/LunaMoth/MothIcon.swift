// The menu bar moth: the same silhouette as OpenChara's trayTemplate.svg (Apache-2.0),
// drawn in code as a template image, so macOS tints it like every other menu bar
// icon (dark on a light bar, light on a dark one). Stopped = the same moth, faded.

import AppKit

enum MothIcon {
    // SVG path data copied from app/Resources/LunaMothTray.svg (viewBox 262 290 500 520).
    private static let halfMoth = [
        "M 506 402 C 490 360 470 328 442 308 C 470 318 496 352 510 394 Z",
        "M 507 436 C 460 408 380 360 318 342 C 290 334 276 344 280 366 C 288 412 330 472 394 508 C 442 535 486 542 504 532 Z",
        "M 503 542 C 455 538 400 556 386 596 C 372 634 392 666 424 672 C 420 716 426 756 444 788 C 450 798 462 796 464 784 C 470 730 476 670 486 626 C 492 596 500 560 503 548 Z",
    ]
    private static let body = "M 512 404 C 530 404 538 426 537 458 C 536 510 526 562 512 588 C 498 562 488 510 487 458 C 486 426 494 404 512 404 Z"

    /// Parses the M / C / Z subset the moth uses.
    private static func path(_ d: String, mirrored: Bool = false) -> NSBezierPath {
        let tokens = d.split(separator: " ").map(String.init)
        let p = NSBezierPath()
        var i = 0
        func pt() -> NSPoint {
            let x = Double(tokens[i])!, y = Double(tokens[i + 1])!
            i += 2
            return NSPoint(x: mirrored ? 1024 - x : x, y: y)
        }
        var op = ""
        while i < tokens.count {
            if ["M", "C", "Z"].contains(tokens[i]) { op = tokens[i]; i += 1 }
            switch op {
            case "M": p.move(to: pt())
            case "C":
                let c1 = pt(), c2 = pt(), end = pt()
                p.curve(to: end, controlPoint1: c1, controlPoint2: c2)
            case "Z": p.close(); op = ""
            default: i += 1
            }
        }
        return p
    }

    static let silhouette: NSBezierPath = {
        let all = NSBezierPath()
        for d in halfMoth {
            all.append(path(d))
            all.append(path(d, mirrored: true))
        }
        all.append(path(body))
        all.append(NSBezierPath(ovalIn: NSRect(x: 512 - 19, y: 404 - 19, width: 38, height: 38)))
        return all
    }()

    /// A template image `height` points tall. `alpha` < 1 reads as "off".
    static func image(height: CGFloat = 17, alpha: CGFloat = 1) -> NSImage {
        let size = NSSize(width: (height * 500 / 520).rounded(), height: height)
        let img = NSImage(size: size, flipped: true) { rect in
            let t = NSAffineTransform()
            t.scale(by: rect.height / 520)
            t.translateX(by: -262, yBy: -290)
            t.translateX(by: 512, yBy: 530)
            t.rotate(byDegrees: -8)
            t.translateX(by: -512, yBy: -530)
            let p = t.transform(silhouette)
            NSColor.black.withAlphaComponent(alpha).setFill()
            p.fill()
            return true
        }
        img.isTemplate = true
        return img
    }
}
