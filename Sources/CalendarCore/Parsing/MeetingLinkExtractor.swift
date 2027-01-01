import Foundation

/// Extracts video-conferencing join URLs (Zoom, Google Meet, Microsoft Teams,
/// FaceTime, Webex) from event location or notes text.
public enum MeetingLinkExtractor {
    private static let compiledRegexes: [NSRegularExpression] = [
        #"https?://(?:[a-z0-9-]+\.)?zoom\.us/(?:j|my|w)/[^\s<>"')\]\}`]+"#,
        #"https?://meet\.google\.com/[a-z]{3}-[a-z]{4}-[a-z]{3}(?:\?[^\s<>"')\]\}`]+)?"#,
        #"https?://teams\.(?:microsoft|live)\.com/(?:l/meetup-join|meet)/[^\s<>"')\]\}`]+"#,
        #"https?://facetime\.apple\.com/join#[^\s<>"')\]\}`]+"#,
        #"https?://(?:[a-z0-9-]+\.)?webex\.com/(?:meet|join)/[^\s<>"')\]\}`]+"#
    ].compactMap { try? NSRegularExpression(pattern: $0, options: [.caseInsensitive]) }

    private static let trailingPunctuation = CharacterSet(charactersIn: ".,;:!?…’”`")

    public static func extractURL(location: String?, notes: String?) -> URL? {
        for candidate in [location, notes].compactMap({ $0 }) {
            if let url = extractURL(from: candidate) {
                return url
            }
        }
        return nil
    }

    public static func extractURL(from text: String) -> URL? {
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        for regex in compiledRegexes {
            guard let match = regex.firstMatch(in: text, options: [], range: range),
                  let matchRange = Range(match.range, in: text) else {
                continue
            }
            let raw = String(text[matchRange]).trimmingCharacters(in: trailingPunctuation)
            if let url = URL(string: raw) {
                return url
            }
        }
        return nil
    }
}
