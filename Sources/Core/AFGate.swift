/// Tracks whether the camera is being driven to focus. The R8 answers DeviceBusy to a
/// record command during an AF drive, so record releases the drive first.
struct AFGate {
    private var generation = 0
    private var active = false

    /// Returns an id for `expire`.
    mutating func begin() -> Int {
        generation += 1
        active = true
        return generation
    }

    /// True when a drive was running and AF cancel has to be sent.
    mutating func release() -> Bool {
        defer { active = false }
        return active
    }

    /// Like `release`, but only if no newer drive has started since `drive`.
    mutating func expire(_ drive: Int) -> Bool {
        return drive == generation && release()
    }

    mutating func reset() { active = false }
}
