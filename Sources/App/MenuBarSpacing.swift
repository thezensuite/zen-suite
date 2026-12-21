import AppKit

// A status button normally draws inside its square content area. AppKit clips
// the image when that area shrinks, even when the padded slot is wide enough.
@MainActor
private final class CompactIcon: NSImageView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

@MainActor
enum MenuBarSpacing {
    // AppKit adds its own side padding. Leave the artwork at 18 pt.
    static let compactLength: CGFloat = 10

    static func needsCompactSpacing(frames: [CGRect], safeArea: CGRect, compactCount: Int) -> Bool {
        // AppKit can start hiding items a little before the camera housing.
        // Allow for the width that expanding all compact buttons would add.
        let reserve = CGFloat(compactCount) * 12 + 36
        // A fully clipped item can sit more than one button inside the notch.
        return frames.contains {
            abs($0.minY - safeArea.minY) <= 5 &&
            $0.maxX > safeArea.minX - 48 && $0.minX < safeArea.minX + reserve
        }
    }

    static func fit(_ items: [NSStatusItem]) {
        guard !items.isEmpty, let top = NSScreen.screens.first?.frame.maxY else { return }
        let areas = NSScreen.screens.compactMap { screen -> CGRect? in
            guard var area = screen.auxiliaryTopRightArea else { return nil }
            area.origin.y = top - area.maxY
            return area
        }
        let compactCount = items.filter { $0.length == compactLength }.count
        guard !areas.isEmpty || compactCount > 0 else { return }
        // IncludingWindow omits buttons clipped by the notch. Read geometry
        // only for this host's own status windows, including offscreen ones.
        let ids = Set(items.compactMap { $0.button?.window?.windowNumber })
        guard let rows = CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]] else { return }
        let frames = rows.compactMap { row -> CGRect? in
            guard let id = row[kCGWindowNumber as String] as? Int, ids.contains(id),
                  let bounds = row[kCGWindowBounds as String] as? NSDictionary else { return nil }
            return CGRect(dictionaryRepresentation: bounds)
        }
        let compact = areas.contains { needsCompactSpacing(frames: frames, safeArea: $0, compactCount: compactCount) }
        for item in items where (item.length == compactLength) != compact {
            guard let button = item.button else { continue }
            if compact, let image = button.image {
                let icon = CompactIcon(frame: CGRect(x: button.bounds.midX - 9, y: button.bounds.midY - 9,
                                                     width: 18, height: 18))
                icon.autoresizingMask = [.minXMargin, .maxXMargin, .minYMargin, .maxYMargin]
                icon.image = image
                icon.setAccessibilityElement(false)
                button.image = nil
                button.addSubview(icon)
                item.length = compactLength
            } else if let icon = button.subviews.compactMap({ $0 as? CompactIcon }).first {
                item.length = NSStatusItem.squareLength
                button.image = icon.image
                icon.removeFromSuperview()
            }
        }
    }
}
