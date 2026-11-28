import Foundation

enum MovieCategory: String, CaseIterable, Identifiable {
    case all = "All Movies"
    case christmas = "Christmas Movies"
    case action = "Action"
    case adventure = "Adventure"
    case animation = "Animation"
    case biography = "Biography"
    case comedy = "Comedy"
    case crime = "Crime"
    case documentary = "Documentary"
    case drama = "Drama"
    case family = "Family"
    case fantasy = "Fantasy"
    case history = "History"
    case horror = "Horror"
    case mystery = "Mystery"
    case romance = "Romance"
    case scienceFiction = "Sci-Fi"
    case sport = "Sport"
    case thriller = "Thriller"
    case war = "War"
    case western = "Western"

    static let visibilityPreferenceKey = "iStreamShowMovieCategories"

    var id: Self { self }

    var label: String { self == .christmas ? "Holiday" : rawValue }

    var genre: String? {
        switch self {
        case .all, .christmas: nil
        default: rawValue
        }
    }

    // Keep this collection usable year-round, independent of seasonal catalog rankings.
    static let christmasMovieIDs = [
        "tt0099785", "tt0319343", "tt4729430", "tt2709692", "tt0097958", "tt0038650",
        "tt0338348", "tt0104940", "tt0111070", "tt0087056", "tt0116705", "tt0039628"
    ]
}
