// Copyright Ryan Francesconi. All Rights Reserved. Revision History at https://github.com/ryanfrancesconi/spfk-utils

#if os(macOS)
    import AppKit

    extension URL {
        /// The file's own icon at low resolution, a custom icon included. A table row uses
        /// `NSWorkspace.FinderIcon.fileType(for:)`, which is cached by type and does not read the file.
        public var finderIcon: NSImage? {
            guard isFileURL, exists else { return nil }

            return NSWorkspace.shared.icon(forFile: path)
        }

        /// Higher resolution finder image
        public var bestImageRepresentation: NSImage? {
            guard isFileURL, exists else { return nil }

            let size = NSSize(equal: 1024)

            guard let rep = NSWorkspace.shared.icon(
                forFile: path
            ).bestRepresentation(
                for: NSRect(size: size),
                context: nil,
                hints: nil
            ) else { return nil }

            let image = NSImage(size: size)

            image.addRepresentation(rep)

            return image
        }

        public var contentTypeIcon: NSImage? {
            guard isFileURL, exists, let utType else { return nil }

            return NSWorkspace.shared.icon(for: utType)
        }
    }
#endif
