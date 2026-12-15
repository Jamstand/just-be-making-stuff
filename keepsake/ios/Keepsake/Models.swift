import Foundation

struct Album: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    /// Hidden albums (and their items) only show after entering the hidden-albums PIN.
    var hidden: Bool? = nil

    var isHidden: Bool { hidden ?? false }
    static let intrudersID = "intruders"
}

enum MediaKind: String, Codable {
    case photo, video
}

struct Item: Codable, Identifiable, Hashable {
    var id: String
    var kind: MediaKind
    var created: Date
    var ext: String
    var albums: [String]
    /// SHA-256 of the original file, used to skip duplicates. Stored only inside the encrypted index.
    var hash: String? = nil
}

enum AddOutcome { case added, duplicate, addedToAlbum, failed }

/// The encrypted catalogue stored on the server as the object "index".
struct LibraryIndex: Codable {
    var albums: [Album] = []
    var items: [Item] = []
}
