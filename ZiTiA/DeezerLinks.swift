import Foundation

enum DeezerLinks {
    static func track(_ url: URL?) -> URL? {
        guard let url, url.scheme == "https", url.host == "www.deezer.com",
              url.path.range(of: "^/track/[1-9][0-9]*$", options: .regularExpression) != nil else {
            return nil
        }
        return url
    }

    static func search(title: String, artist: String) -> (app: URL, web: URL)? {
        let query = "\(title) \(artist)".trimmingCharacters(in: .whitespacesAndNewlines)
        let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        guard !query.isEmpty,
              let encoded = query.addingPercentEncoding(withAllowedCharacters: unreserved),
              let app = URL(string: "deezer://www.deezer.com/search/\(encoded)"),
              let web = URL(string: "https://www.deezer.com/search/\(encoded)") else { return nil }
        return (app, web)
    }
}
