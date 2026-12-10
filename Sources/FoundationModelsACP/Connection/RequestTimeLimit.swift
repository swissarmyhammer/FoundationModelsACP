/// How long a connection waits for the response to each request that it
/// sends, when the call gives no time limit of its own.
///
/// Each connection states this choice when it is made. The package states no
/// number: a host that wants a limit gives its own value, and states where
/// that value comes from.
///
/// A call such as `Connection.request(method:params:timeout:)` can give its
/// own `timeout`. That value wins over this choice for that one call.
public enum RequestTimeLimit: Hashable, Sendable {
    /// No time limit. A request waits until the peer replies, the connection
    /// closes, or the caller cancels the request.
    ///
    /// A request that waits for a person, such as
    /// `AgentSideConnection.requestPermission(_:)`, can wait for any length
    /// of time.
    case noLimit

    /// The connection fails a request with `ConnectionError.timedOut` when
    /// the peer does not reply within the given duration.
    ///
    /// - Parameter limit: How long the connection waits for the response.
    case after(_ limit: Duration)
}
