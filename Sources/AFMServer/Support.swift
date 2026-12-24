import Foundation
import AFMKit

/// Serialises model work. The on-device model handles one request at a time per process best.
public actor ModelGate {
    private var busy = false
    private var waiters: [(id: Int, turn: CheckedContinuation<Void, Error>)] = []
    private var nextID = 0
    public init() {}

    /// Waits for a turn. Throws CancellationError if the task is cancelled while it waits.
    func acquire() async throws {
        try Task.checkCancellation()
        if !busy { busy = true; return }
        let id = nextID
        nextID += 1
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (turn: CheckedContinuation<Void, Error>) in
                if Task.isCancelled { turn.resume(throwing: CancellationError()) } else { waiters.append((id: id, turn: turn)) }
            }
        } onCancel: {
            Task { await self.leave(id) }
        }
    }

    private func leave(_ id: Int) {
        guard let i = waiters.firstIndex(where: { $0.id == id }) else { return }   // already had its turn
        waiters.remove(at: i).turn.resume(throwing: CancellationError())
    }

    func release() {
        if waiters.isEmpty { busy = false } else { waiters.removeFirst().turn.resume() }
    }

    public func serial<T>(_ op: () async throws -> T) async throws -> T {
        try await acquire()
        defer { release() }
        try Task.checkCancellation()
        return try await op()
    }
}

enum JSONValue {
    static func encode(_ obj: Any) -> Data {
        (try? JSONSerialization.data(withJSONObject: obj, options: [.withoutEscapingSlashes])) ?? Data("{}".utf8)
    }
    static func string(_ obj: Any) -> String { String(decoding: encode(obj), as: UTF8.self) }
    static func parse(_ text: String) -> Any? {
        guard let d = text.data(using: .utf8) else { return nil }
        return try? JSONSerialization.jsonObject(with: d, options: [.fragmentsAllowed])
    }
}

extension Dictionary where Key == String, Value == Any {
    func str(_ k: String) -> String? {
        if let s = self[k] as? String { return s }
        if let n = self[k] as? NSNumber { return n.stringValue }
        return nil
    }
    func double(_ k: String) -> Double? { (self[k] as? NSNumber)?.doubleValue ?? (self[k] as? String).flatMap(Double.init) }
    func int(_ k: String) -> Int? { (self[k] as? NSNumber)?.intValue ?? (self[k] as? String).flatMap(Int.init) }
    func bool(_ k: String) -> Bool? {
        if let b = self[k] as? Bool { return b }
        if let s = self[k] as? String { return ["true", "1", "yes"].contains(s.lowercased()) }
        return nil
    }
}
