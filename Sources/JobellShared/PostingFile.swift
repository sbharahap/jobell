import CoreTransferable
import Foundation
import JobellKit
import UniformTypeIdentifiers

/// A saved posting as something the share sheet can send, written to a `.jobell` file only when
/// the user picks a destination such as AirDrop.
struct PostingFile: Transferable {
    let transfer: PostingTransfer

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .jobellPosting) { file in
            let folder = FileManager.default.temporaryDirectory
                .appendingPathComponent("send-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appendingPathComponent(file.transfer.fileName)
            try file.transfer.encoded().write(to: url)
            return SentTransferredFile(url)
        }
    }
}
