/// How fast the monitor polls the camera.
enum LiveViewPolicy {
    /// 50p and faster movie formats need the top rate whatever the setting says.
    static func requiresTop(isStills: Bool, fps: Double?) -> Bool {
        return !isStills && (fps ?? 0) >= 50
    }

    static func rate(prefersTop: Bool, requiresTop: Bool, transferring: Bool) -> Double {
        if transferring { return 8 } // leave the cable to the card export
        return prefersTop || requiresTop ? 45 : 30
    }
}
