import Foundation

extension DocumentReview {
    /// A private, local transfer bundle. No I/O until the authorized document
    /// host explicitly chooses where to write it. The original stays in Folio.
    public func localFiles() -> FileWrapper {
        FileWrapper(directoryWithFileWrappers: [
            "graph.jsonld": FileWrapper(regularFileWithContents: graph),
            "selection.json": FileWrapper(regularFileWithContents: receipt)
        ])
    }
}
