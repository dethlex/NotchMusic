import Foundation

/// A source of the sound another app is playing.
protocol AudioTap: AnyObject {
    /// `handler` gets mono samples and their sample rate on a queue of the tap's own.
    func start(handler: @escaping (UnsafeBufferPointer<Float>, Double) -> Void)
    func stop()
}
