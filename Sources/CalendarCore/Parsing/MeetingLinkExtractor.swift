import Foundation

/// Extracts video-conferencing join URLs (Zoom, Google Meet, Microsoft Teams,
/// FaceTime, Webex) from event location or notes text.
public enum MeetingLinkExtractor {
    private static let patterns: [String] = [
        #"https?://(?:[a-z0-9-]+\.)?zoom\.us/(?:j|my|w)/[^\s<>"')\]\}]+(?:\?[^\s<>"')\]\}]+)?"#,
        #"https?://meet\.google\.com/[a-z]{3}-[a-z]{4}-[a-z]{3}(?:\?[^\s<>"')\]\}]+)?"#,
        #"https?://teams\.(?:microsoft|live)\.com/(?:l/meetup-join|meet)/[^\s<>"')\]\}]+"#,
        #"https?://facetime\.apple\.com/join#[^\s<>"')\]\}]+"#,
        #"https?://[a-z0-9-]+\.webex\.com/(?:meet|join)/[^\s<>"')\]\}]+"#
    ]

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
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
                  let match = regex.firstMatch(in: text, options: [], range: range),
                  let matchRange = Range(match.range, in: text) else {
                continue
            }
            let raw = String(text[matchRange]).trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!?"))
            if let url = URL(string: raw) {
                return url
            }
        }
        return nil
    }
}
