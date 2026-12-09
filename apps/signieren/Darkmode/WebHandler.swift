import Foundation

/// Safari web extension principal class; the work happens in content.js. No native messaging.
final class WebHandler: NSObject, NSExtensionRequestHandling {
    func beginRequest(with context: NSExtensionContext) { context.completeRequest(returningItems: nil) }
}
