/// How fast the monitor polls the camera.
enum LiveViewPolicy {
    static func requiresTop(isStills: Bool, fps: Double?) -> Bool { return false }
    static func rate(prefersTop: Bool, requiresTop: Bool, transferring: Bool) -> Double { return 0 }
}
