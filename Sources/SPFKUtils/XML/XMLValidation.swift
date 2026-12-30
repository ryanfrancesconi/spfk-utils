// Copyright Ryan Francesconi. All Rights Reserved. Revision History at https://github.com/ryanfrancesconi/spfk-utils

import Foundation
import SPFKXML

/// Well-formedness check for XML text such as an XMP packet or an iXML chunk.
public enum XMLValidation {
    public enum Result: Sendable, Equatable {
        /// Well-formed; carries the document indented with tabs, everything else in it kept.
        case valid(prettyPrinted: String)
        case invalid(errorDescription: String)
    }

    public static func validate(string: String) -> Result {
        do {
            return try .valid(prettyPrinted: MarkupDocument(xml: string).prettyPrinted)
        } catch {
            return .invalid(errorDescription: errorDescription(error as NSError, in: string))
        }
    }

    /// "XML parse error:" plus the line and column, or that there is no element: the `XMLParser`
    /// error's `localizedDescription` names only the domain and code.
    private static func errorDescription(_ error: NSError, in string: String) -> String {
        var message = "XML parse error:"

        guard let line = error.userInfo["NSXMLParserErrorLineNumber"] as? Int, !lacksElement(string, error: error) else {
            return message + " no XML element found"
        }

        message += " (line \(line)"
        if let column = error.userInfo["NSXMLParserErrorColumn"] as? Int {
            message += ", column \(column)"
        }
        return message + ")"
    }

    /// Whether the parser ran out of document without meeting a start tag.
    private static func lacksElement(_ string: String, error: NSError) -> Bool {
        let isMissingDocument = [.emptyDocumentError, .prematureDocumentEndError].contains(XMLParser.ErrorCode(rawValue: error.code))
        return isMissingDocument && string.range(of: "<[^!?]", options: .regularExpression) == nil
    }
}
