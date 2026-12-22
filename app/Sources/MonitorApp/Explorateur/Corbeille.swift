import Foundation

/// Mise a la corbeille d'un element. Jamais de suppression definitive.
public protocol Corbeille: Sendable {
    func jeter(_ url: URL) throws
}

public struct CorbeilleSysteme: Corbeille {
    public init() {}

    public func jeter(_ url: URL) throws {
        try FileManager.default.trashItem(at: url, resultingItemURL: nil)
    }
}
