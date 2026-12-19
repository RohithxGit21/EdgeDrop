/// Chooses the signature effect for each new transfer: random, but never the same one twice in a row.
struct EffectPicker {
    private var last: Effect?

    mutating func next() -> Effect {
        let pick = Effect.allCases.filter { $0 != last }.randomElement()!
        last = pick
        return pick
    }
}
