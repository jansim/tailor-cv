import Foundation

/// The states to go back to with Undo and forward to with Redo.
///
/// Each change records the state from before it. Changes with the same key in quick succession,
/// such as typing in one field, are one step: undoing them goes back to before the first.
public struct UndoHistory<State>: Sendable where State: Sendable {
    public private(set) var undoStack: [State] = []
    public private(set) var redoStack: [State] = []
    /// The most steps kept; the oldest are forgotten.
    public var limit: Int
    /// How long after a change one with the same key still joins its step.
    public var coalescing: TimeInterval

    private var lastKey: String?
    private var lastTime: Date?

    public init(limit: Int = 200, coalescing: TimeInterval = 2) {
        self.limit = limit
        self.coalescing = coalescing
    }

    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }

    /// Records `before`, the state a change starts from. A change makes redoing impossible.
    public mutating func record(_ before: State, key: String? = nil, at time: Date = Date()) {
        defer {
            lastKey = key
            lastTime = time
        }
        redoStack = []
        if let key, key == lastKey, let lastTime, time.timeIntervalSince(lastTime) < coalescing, !undoStack.isEmpty { return }
        undoStack.append(before)
        if undoStack.count > limit { undoStack.removeFirst(undoStack.count - limit) }
    }

    /// The state to go back to from `current`, which Redo then returns to; nil if there is none.
    public mutating func undo(_ current: State) -> State? {
        guard let state = undoStack.popLast() else { return nil }
        redoStack.append(current)
        lastKey = nil
        return state
    }

    /// The state to go forward to from `current`, which Undo then returns to; nil if there is none.
    public mutating func redo(_ current: State) -> State? {
        guard let state = redoStack.popLast() else { return nil }
        undoStack.append(current)
        lastKey = nil
        return state
    }

    /// Ends the current step, so the next change starts a new one even with the same key.
    public mutating func endStep() {
        lastKey = nil
    }

    public mutating func clear() {
        undoStack = []
        redoStack = []
        lastKey = nil
    }
}
