import Alamofire
import Foundation

/// A `SessionDelegate` subclass that handles `needNewBodyStream` for
/// `.data` and `.file` upload types, preventing the crash in Alamofire's
/// default implementation which only supports `.stream`.
///
/// For `.stream` uploads and untracked tasks, the superclass implementation
/// is used unchanged.
///
/// See: https://a8c.sentry.io/issues/WOOCOMMERCE-IOS-1PHM
///
final class StreamableUploadSessionDelegate: SessionDelegate, @unchecked Sendable {

    let uploadStreamProvider = UploadStreamProvider()

    #if DEBUG
    private weak var owner: Alamofire.Session?
    #endif

    static func makeSession(configuration: URLSessionConfiguration, interceptor: RequestInterceptor?) -> Alamofire.Session {
        let delegate = StreamableUploadSessionDelegate()
        let session = Alamofire.Session(
            configuration: configuration,
            delegate: delegate,
            interceptor: interceptor,
            eventMonitors: [delegate.uploadStreamProvider]
        )
        #if DEBUG
        delegate.owner = session
        #endif
        return session
    }

    override func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        needNewBodyStream completionHandler: @escaping (InputStream?) -> Void
    ) {
        switch uploadStreamProvider.uploadable(for: task.taskIdentifier) {
        case .data(let data):
            completionHandler(InputStream(data: data))
        case .file(let url, _):
            completionHandler(InputStream(url: url))
        case .stream:
            super.urlSession(session, task: task, needNewBodyStream: completionHandler)
        case .none:
            completionHandler(nil)
        }
    }

    #if DEBUG
    override func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void
    ) {
        guard let owner else {
            completionHandler(.allow)
            return
        }
        withExtendedLifetime(owner) {
            super.urlSession(session, dataTask: dataTask, didReceive: response, completionHandler: completionHandler)
        }
    }

    override func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard let owner else {
            return
        }
        withExtendedLifetime(owner) {
            super.urlSession(session, dataTask: dataTask, didReceive: data)
        }
    }
    #endif
}
