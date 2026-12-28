import Foundation
import Testing
@testable import Networking

struct URLContainmentTests {
    private let directory = URL(fileURLWithPath: "/container/tmp", isDirectory: true)

    @Test(arguments: [
        "/container/tmp/catalog.json",
        "/container/tmp/nested/catalog.json"
    ])
    func test_isContained_when_path_is_inside_directory_then_returns_true(path: String) {
        // Given
        let url = URL(fileURLWithPath: path)

        // When
        let isContained = url.isContained(in: directory)

        // Then
        #expect(isContained)
    }

    @Test(arguments: [
        "/container/tmp",
        "/container/tmp-other/catalog.json",
        "/container/catalog.json",
        "/elsewhere/catalog.json"
    ])
    func test_isContained_when_path_is_not_inside_directory_then_returns_false(path: String) {
        // Given
        let url = URL(fileURLWithPath: path)

        // When
        let isContained = url.isContained(in: directory)

        // Then
        #expect(isContained == false)
    }
}
