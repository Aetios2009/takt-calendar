import Foundation
import Network

public final class NetworkPathMonitor: NetworkPathMonitoring, @unchecked Sendable {
    private let monitor: NWPathMonitor
    private let queue = DispatchQueue(label: "com.aetios2009.takt.network-monitor")
    private let lock = NSLock()
    private var _currentState: NetworkPathState
    private var continuations: [UUID: AsyncStream<NetworkPathState>.Continuation] = [:]

    public init(monitor: NWPathMonitor = NWPathMonitor()) {
        self.monitor = monitor
        self._currentState = NetworkPathState(
            isSatisfied: monitor.currentPath.status == .satisfied,
            isConstrained: monitor.currentPath.isConstrained,
            isExpensive: monitor.currentPath.isExpensive
        )

        monitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            let newState = NetworkPathState(
                isSatisfied: path.status == .satisfied,
                isConstrained: path.isConstrained,
                isExpensive: path.isExpensive
            )
            self.handleStateUpdate(newState)
        }
        monitor.start(queue: queue)
    }

    deinit {
        monitor.pathUpdateHandler = nil
        monitor.cancel()
        let activeContinuations = lock.withLock { () -> [AsyncStream<NetworkPathState>.Continuation] in
            let values = Array(continuations.values)
            continuations.removeAll()
            return values
        }
        for continuation in activeContinuations {
            continuation.finish()
        }
    }

    public var currentState: NetworkPathState {
        lock.withLock { _currentState }
    }

    public func stateUpdates() -> AsyncStream<NetworkPathState> {
        let id = UUID()
        return AsyncStream { continuation in
            let initial = lock.withLock { () -> NetworkPathState in
                continuations[id] = continuation
                return _currentState
            }
            continuation.yield(initial)
            continuation.onTermination = { [weak self] _ in
                self?.removeContinuation(for: id)
            }
        }
    }

    private func handleStateUpdate(_ newState: NetworkPathState) {
        let targets: [AsyncStream<NetworkPathState>.Continuation] = lock.withLock {
            guard newState != _currentState else {
                return []
            }
            _currentState = newState
            return Array(continuations.values)
        }
        for continuation in targets {
            continuation.yield(newState)
        }
    }

    private func removeContinuation(for id: UUID) {
        _ = lock.withLock {
            continuations.removeValue(forKey: id)
        }
    }
}

public final class StaticNetworkPathMonitor: NetworkPathMonitoring, @unchecked Sendable {
    private let lock = NSLock()
    private var _currentState: NetworkPathState
    private var continuations: [UUID: AsyncStream<NetworkPathState>.Continuation] = [:]

    public init(initialState: NetworkPathState = .online) {
        self._currentState = initialState
    }

    deinit {
        let activeContinuations = lock.withLock { () -> [AsyncStream<NetworkPathState>.Continuation] in
            let values = Array(continuations.values)
            continuations.removeAll()
            return values
        }
        for continuation in activeContinuations {
            continuation.finish()
        }
    }

    public var currentState: NetworkPathState {
        lock.withLock { _currentState }
    }

    public func setState(_ state: NetworkPathState) {
        let targets: [AsyncStream<NetworkPathState>.Continuation] = lock.withLock {
            guard state != _currentState else {
                return []
            }
            _currentState = state
            return Array(continuations.values)
        }
        for continuation in targets {
            continuation.yield(state)
        }
    }

    public func stateUpdates() -> AsyncStream<NetworkPathState> {
        let id = UUID()
        return AsyncStream { continuation in
            let initial = lock.withLock { () -> NetworkPathState in
                continuations[id] = continuation
                return _currentState
            }
            continuation.yield(initial)
            continuation.onTermination = { [weak self] _ in
                self?.removeContinuation(for: id)
            }
        }
    }

    private func removeContinuation(for id: UUID) {
        _ = lock.withLock {
            continuations.removeValue(forKey: id)
        }
    }
}
