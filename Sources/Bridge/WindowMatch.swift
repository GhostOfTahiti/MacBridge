import Foundation

/// Accessibility and ScreenCaptureKit return different window lists, in different orders.
package struct WindowMatch {
    let title: String, frame: CGRect
    package init(_ title: String, _ frame: CGRect) { self.title = title; self.frame = frame }

    package func index(in windows: [WindowMatch]) -> Int? {
        let matches = windows.indices.filter { i in
            let w = windows[i]
            guard title.isEmpty || w.title.isEmpty || title == w.title else { return false }
            if frame.isEmpty { return !title.isEmpty && w.title == title || windows.count == 1 }
            return abs(w.frame.minX - frame.minX) <= 1 && abs(w.frame.minY - frame.minY) <= 1
                && abs(w.frame.width - frame.width) <= 1 && abs(w.frame.height - frame.height) <= 1
        }
        return matches.count == 1 ? matches.first : nil
    }
}
