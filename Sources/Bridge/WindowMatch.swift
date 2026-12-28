import Foundation

/// Accessibility and ScreenCaptureKit return different window lists, in different orders.
package struct WindowMatch {
    let title: String, frame: CGRect
    package init(_ title: String, _ frame: CGRect) { self.title = title; self.frame = frame }

    /// Chrome appends the browser and sometimes a profile to the page title in Accessibility.
    package func chromeIndex(in windows: [WindowMatch]) -> Int? {
        guard !title.isEmpty, !frame.isEmpty else { return nil }
        let browser = title + " - Google Chrome"
        let candidates = windows.indices.filter {
            let name = windows[$0].title
            return name == title || name == browser || name.hasPrefix(browser + " - ")
        }
        let target = WindowMatch("", frame)
        return target.index(in: candidates.map { windows[$0] }).map { candidates[$0] }
    }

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
