import Foundation

/// Fenetre glissante de mesures, du plus ancien au plus recent.
///
/// Les sparklines montrent six minutes a 1 s, soit 360 points (spec 16.3). Un
/// tableau qu'on tronque par la tete recopie tout a chaque ecriture ; un
/// tampon circulaire ecrit a un seul endroit. A 360 points la difference est
/// theorique, mais l'ecriture a lieu chaque seconde pendant des heures.
struct MetricsRing<T> {
    private var storage: [T] = []
    private var head = 0
    let capacity: Int

    init(capacity: Int) {
        // Une capacite nulle rendrait `append` indefini ; on la ramene a 1
        // plutot que de faire echouer un appelant qui aurait mal calcule.
        self.capacity = max(1, capacity)
    }

    var count: Int { storage.count }

    /// Du plus ancien au plus recent — l'ordre du trace.
    var values: [T] {
        guard storage.count == capacity else { return storage }
        return Array(storage[head...] + storage[..<head])
    }

    mutating func append(_ value: T) {
        if storage.count < capacity {
            storage.append(value)
        } else {
            storage[head] = value
            head = (head + 1) % capacity
        }
    }
}
