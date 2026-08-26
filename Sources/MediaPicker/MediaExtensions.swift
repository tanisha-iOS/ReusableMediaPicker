//
//  MediaExtensions.swift
//  ReusableMediaPicker
//
//  Small formatting helpers used by consuming views to display picker results.
//

import Foundation

public extension TimeInterval {
    /// Formats a duration as `m:ss` (or `h:mm:ss` past one hour), e.g. `1:04`.
    ///
    /// Computed manually rather than via `DateComponentsFormatter`: that formatter's `.pad`
    /// zero-formatting behavior pads *every* component uniformly — including the leftmost one
    /// (`"00:45"`) — with no option to pad only the trailing components the way video players
    /// conventionally display duration (`"0:45"`). It's also locale-dependent in ways that make
    /// the output harder to test deterministically; this gives a fixed, predictable format.
    var formattedDuration: String {
        let totalSeconds = max(0, Int(self.rounded()))
        let hours = totalSeconds / 3600
        let minutes = (totalSeconds % 3600) / 60
        let seconds = totalSeconds % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%d:%02d", minutes, seconds)
    }
}

public extension Int {
    /// Formats a byte count using the platform's standard file-size style, e.g. `4.2 MB`.
    var formattedFileSize: String {
        ByteCountFormatter.string(fromByteCount: Int64(self), countStyle: .file)
    }
}
