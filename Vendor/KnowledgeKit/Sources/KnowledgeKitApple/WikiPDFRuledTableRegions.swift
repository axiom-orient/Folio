import CoreGraphics
import Foundation

/// Finds candidate areas only. Intersections around illustrations can produce
/// false positives and must be checked by the table recognizer.
enum WikiPDFRuledTableRegions {
  private struct Line {
    let axis: Int
    let lower: Int
    let upper: Int
  }

  static func candidates(in image: CGImage) throws -> [CGRect] {
    let width = image.width, height = image.height, stride = image.bytesPerRow
    guard image.bitsPerPixel == 8, width >= 32, height >= 32, width <= 2_200, height <= 2_200,
      stride >= width, let bytes = image.dataProvider?.data,
      CFDataGetLength(bytes) >= stride * height, let pixels = CFDataGetBytePtr(bytes) else { return [] }
    defer { withExtendedLifetime(bytes) {} }

    let horizontal = try lines(tracks: height, length: width, minimum: Int((Double(width) * 0.065).rounded())) {
      pixels[$0 * stride + $1]
    }
    let vertical = try lines(tracks: width, length: height, minimum: Int((Double(height) * 0.022).rounded())) {
      pixels[$1 * stride + $0]
    }
    guard !horizontal.isEmpty, !vertical.isEmpty,
      horizontal.count * vertical.count <= 1_000_000 else { return [] }
    let horizontalCount = horizontal.count
    var parents = Array(0..<(horizontalCount + vertical.count))

    func root(_ index: Int) -> Int {
      var current = index
      while current != parents[current] {
        parents[current] = parents[parents[current]]
        current = parents[current]
      }
      return current
    }
    for (index, row) in horizontal.enumerated() {
      try Task.checkCancellation()
      for (columnIndex, column) in vertical.enumerated() where
        (row.lower - 4...row.upper + 4).contains(column.axis) &&
        (column.lower - 4...column.upper + 4).contains(row.axis) {
        let first = root(index), second = root(horizontalCount + columnIndex)
        if first != second { parents[first] = second }
      }
    }

    var groups: [Int: (rows: [Line], columns: [Line])] = [:]
    for (index, line) in horizontal.enumerated() {
      groups[root(index), default: ([], [])].rows.append(line)
    }
    for (index, line) in vertical.enumerated() {
      groups[root(horizontalCount + index), default: ([], [])].columns.append(line)
    }
    let imageBox = CGRect(x: 0, y: 0, width: width, height: height)
    return groups.values.compactMap { rows, columns -> CGRect? in
      guard distinctTracks(in: rows) >= 4, distinctTracks(in: columns) >= 3,
        let rowLeft = rows.map(\.lower).min(), let rowRight = rows.map(\.upper).max(),
        let columnTop = columns.map(\.lower).min(), let columnBottom = columns.map(\.upper).max(),
        let columnLeft = columns.first?.axis, let columnRight = columns.last?.axis,
        let rowTop = rows.first?.axis, let rowBottom = rows.last?.axis else { return nil }
      let left = min(rowLeft, columnLeft), right = max(rowRight, columnRight)
      let top = min(columnTop, rowTop), bottom = max(columnBottom, rowBottom)
      let padding = 9.0
      return CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1)
        .insetBy(dx: -padding, dy: -padding).intersection(imageBox)
    }.sorted {
      if $0.minY != $1.minY { return $0.minY < $1.minY }
      if $0.minX != $1.minX { return $0.minX < $1.minX }
      if $0.width != $1.width { return $0.width < $1.width }
      return $0.height < $1.height
    }
  }

  private static func lines(tracks: Int, length: Int, minimum: Int,
    pixel: (_ track: Int, _ offset: Int) -> UInt8) throws -> [Line] {
    var result: [Line] = []
    for track in 0..<tracks {
      try Task.checkCancellation()
      var first: Int?
      var last = 0
      for offset in 0..<length where pixel(track, offset) < 112 {
        if let start = first, offset - last > 5 {
          if last - start + 1 >= minimum { result.append(Line(axis: track, lower: start, upper: last)) }
          first = nil
        }
        if first == nil { first = offset }
        last = offset
      }
      if let start = first, last - start + 1 >= minimum {
        result.append(Line(axis: track, lower: start, upper: last))
      }
      if result.count > 4_096 { return [] }
    }
    return result
  }

  private static func distinctTracks(in lines: [Line]) -> Int {
    guard let first = lines.first else { return 0 }
    var tracks = 1
    var previous = first.axis
    for line in lines.dropFirst() {
      if line.axis - previous > 5 { tracks += 1 }
      previous = line.axis
    }
    return tracks
  }
}
