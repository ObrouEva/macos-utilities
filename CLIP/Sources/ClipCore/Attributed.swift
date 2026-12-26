import AppKit

extension Words {
    static func attributed(_ data: Data, rtfd: Bool) -> String? {
        rtfd ? NSAttributedString(rtfd: data, documentAttributes: nil)?.string : NSAttributedString(rtf: data, documentAttributes: nil)?.string
    }
}
