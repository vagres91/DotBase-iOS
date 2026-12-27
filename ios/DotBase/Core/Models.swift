import Foundation

struct Track: Codable, Identifiable, Hashable {
    /// Path relative to the app's Documents folder.
    var id: String
    var title: String
    var artist: String
    var album: String
    var albumArtist: String?
    var genre: String?
    var year: String?
    var trackNo: Int?
    var duration: Double
    var hasArt: Bool
    var size: Int64
    var mtime: Double
    var added: Double

    var ext: String { (id as NSString).pathExtension.uppercased() }
    var displayAlbumArtist: String { albumArtist ?? artist }
}

struct Playlist: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var trackIDs: [String] = []
    /// Bumped when the user picks a new photo, so the image is reloaded.
    var coverRev: Int?
}

struct Album: Identifiable, Hashable {
    let id: String
    let title: String
    let artist: String
    let tracks: [Track]
    var artTrack: Track? { tracks.first { $0.hasArt } }
    var year: String? { tracks.compactMap(\.year).first }
}

struct Artist: Identifiable, Hashable {
    var id: String { name }
    let name: String
    let tracks: [Track]
    var artTrack: Track? { tracks.first { $0.hasArt } }
}

/// One entry in the play queue. The same song can be queued twice, so entries get their own id.
struct QItem: Identifiable, Equatable {
    let id = UUID()
    let track: Track
    /// Put in the queue by hand (Play Next / Add to Queue): shuffle on/off keeps it right after the current song.
    var queued = false
}

struct FoundFile {
    let id: String
    let url: URL
    let size: Int64
    let mtime: Double
}
