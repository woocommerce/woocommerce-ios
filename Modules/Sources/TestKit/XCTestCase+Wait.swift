import Synchronization
import XCTest
import Nimble

// Most test doubles respond on the next run loop turn. Keep the retry interval short without reducing timeouts.
private let pollInterval = NimbleTimeInterval.milliseconds(1)

extension XCTestCase {
    /// Creates an XCTestExpectation and waits for `block` to call `fulfill()`.
    ///
    /// Example usage:
    ///
    /// ```
    /// waitForExpectation(timeout: TimeInterval(10)) { expectation in
    ///     doSomethingInTheBackground {
    ///         expectation.fulfill()
    ///     }
    /// }
    /// ```
    ///
    public func waitForExpectation(description: String? = nil,
                                   count: Int = 1,
                                   timeout: TimeInterval = 5.0,
                                   _ block: (XCTestExpectation) -> ()) {
        let exp = expectation(description: description ?? "")
        exp.expectedFulfillmentCount = count
        block(exp)
        wait(for: [exp], timeout: timeout)
    }

    /// Waits until `condition` returns `true`.
    ///
    /// Example usage:
    ///
    /// ```
    /// var valueThatIsUpdatedAsynchronously: Int = 0
    ///
    /// waitUntil {
    ///     valueThatIsUpdatedAsynchronously > 5
    /// }
    /// ```
    ///
    @available(*, noasync, message: "Use await until(expression:) instead!")
    public func waitUntil(fileID: String = #fileID,
                          file: FileString = #filePath,
                          line: UInt = #line,
                          column: UInt = #column,
                          timeout: TimeInterval = 5.0,
                          _ expression: @escaping () throws -> Bool) {
        _ = expect(fileID: fileID, file: file, line: line, column: column, expression)
            .toEventually(beTrue(), timeout: .seconds(Int(timeout)), pollInterval: pollInterval)
    }

    /// Waits until `condition` returns `true` in async conext.
    ///
    /// Example usage:
    ///
    /// ```
    /// var valueThatIsUpdatedAsynchronously: Int = 0
    ///
    /// await until {
    ///     valueThatIsUpdatedAsynchronously > 5
    /// }
    /// ```
    ///
    public func until(fileID: String = #fileID,
                      file: FileString = #filePath,
                      line: UInt = #line,
                      column: UInt = #column,
                      timeout: TimeInterval = 5.0,
                      _ expression: @escaping () throws -> Bool) async {
        _ = await expect(fileID: fileID, file: file, line: line, column: column, expression)
            .toEventually(beTrue(), timeout: .seconds(Int(timeout)), pollInterval: pollInterval)
    }

    /// Waits until a value is provided by a promise (block) and returns that value.
    ///
    /// ## Example Usage
    ///
    /// ```
    /// let value: String = waitFor { promise in
    ///     fetchFromAPI { responseString in
    ///         promise(responseString)
    ///     }
    /// }
    ///
    /// XCTAssertEquals("expected_value", value)
    /// ```
    ///
    public func waitFor<ValueType>(file: StaticString = #filePath,
                                   line: UInt = #line,
                                   timeout: TimeInterval = 5.0,
                                   awaiting: @escaping (_ promise: (@escaping (ValueType) -> Void)) throws -> Void) rethrows -> ValueType {
        let exp = expectation(description: "Expect promise to be called.")

        var receivedValue: ValueType? = nil
        let promise: (ValueType) -> Void = { value in
            receivedValue = value
            exp.fulfill()
        }

        try awaiting(promise)

        let result = XCTWaiter.wait(for: [exp], timeout: timeout)
        switch result {
        case .timedOut:
            XCTFail("Timed out waiting for done callback to be called.", file: file, line: line)
        default:
            break
        }

        return receivedValue!
    }

    /// Async/await version of `waitFor`, as `XCTWaiter.wait(for:timeout:)` does not support concurrency in `waitFor`.
    @MainActor
    public func waitForAsync<ValueType>(file: StaticString = #filePath,
                                        line: UInt = #line,
                                        timeout: TimeInterval = 5.0,
                                        awaiting: @escaping @MainActor (_ promise: (@escaping (ValueType) -> Void)) async throws -> Void)
    async rethrows -> ValueType {
        let exp = expectation(description: "Expect promise to be called.")

        var receivedValue: ValueType? = nil
        let promise: (ValueType) -> Void = { value in
            receivedValue = value
            exp.fulfill()
        }

        // `awaiting` is executed in a task closure so that the function can return whenever the expectation
        // is fulfilled before `awaiting` completes.
        Task { @MainActor in
            do {
                try await awaiting(promise)
            } catch {
                XCTFail("`awaiting` threw an error: \(error)", file: file, line: line)
            }
        }

        await fulfillment(of: [exp], timeout: timeout)
        return receivedValue!
    }

    /// Calls `body` with a `@Sendable` completion and returns the value passed to it.
    /// Fails the test if the completion is not called within `timeout`.
    ///
    /// Example usage:
    ///
    /// ```
    /// let result: Result<Site, Error> = try await waitForCompletion { completion in
    ///     store.onAction(WordPressSiteAction.fetchSiteInfo(siteURL: siteURL, completion: completion))
    /// }
    /// ```
    ///
    @MainActor
    public func waitForCompletion<ValueType: Sendable>(file: StaticString = #filePath,
                                                     line: UInt = #line,
                                                     timeout: TimeInterval = 5.0,
                                                     _ body: (_ completion: @escaping @Sendable (ValueType) -> Void) -> Void) async throws -> ValueType {
        let exp = expectation(description: "Expect completion to be called.")

        let receivedValue = Mutex<ValueType?>(nil)
        body { value in
            receivedValue.withLock { $0 = value }
            exp.fulfill()
        }

        await fulfillment(of: [exp], timeout: timeout)
        return try XCTUnwrap(receivedValue.withLock { $0 }, file: file, line: line)
    }
}
