struct AFGate {
    mutating func begin() -> Int { return 0 }
    mutating func release() -> Bool { return false }
    mutating func expire(_ drive: Int) -> Bool { return false }
    mutating func reset() {}
}
