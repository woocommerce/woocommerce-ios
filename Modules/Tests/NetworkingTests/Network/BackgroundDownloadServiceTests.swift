import Foundation
import Testing
@testable import Networking

struct BackgroundDownloadServiceTests {
    private let fileManager = FileManager.default

    @Test func test_didFinishDownloading_when_url_names_an_existing_file_then_saves_under_a_generated_name() throws {
        // Given
        let temporaryDirectory = fileManager.temporaryDirectory
        let existingFile = temporaryDirectory.appendingPathComponent("\(UUID().uuidString).sqlite")
        try "original".write(to: existingFile, atomically: true, encoding: .utf8)
        defer { try? fileManager.removeItem(at: existingFile) }

        let downloadedContent = UUID().uuidString
        let downloadLocation = temporaryDirectory.appendingPathComponent("\(UUID().uuidString).tmp")
        try downloadedContent.write(to: downloadLocation, atomically: true, encoding: .utf8)

        let url = try #require(URL(string: "https://example.com/\(existingFile.lastPathComponent)"))
        let session = URLSession(configuration: .background(withIdentifier: "BackgroundDownloadServiceTests.\(UUID().uuidString)"))
        defer { session.invalidateAndCancel() }
        let downloadTask = session.downloadTask(with: url)

        // When
        BackgroundDownloadService().urlSession(session, downloadTask: downloadTask, didFinishDownloadingTo: downloadLocation)

        // Then
        #expect(try String(contentsOf: existingFile, encoding: .utf8) == "original")

        let savedFiles = try fileManager.contentsOfDirectory(at: temporaryDirectory, includingPropertiesForKeys: nil)
            .filter { (try? String(contentsOf: $0, encoding: .utf8)) == downloadedContent }
        defer { savedFiles.forEach { try? fileManager.removeItem(at: $0) } }
        #expect(savedFiles.count == 1)
        #expect(savedFiles.first != downloadLocation)
    }
}
