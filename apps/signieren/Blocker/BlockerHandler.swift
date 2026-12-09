import Foundation

/// Safari content blocker: hands Safari the bundled rule list. On/off per Safari settings.
final class BlockerHandler: NSObject, NSExtensionRequestHandling {
    func beginRequest(with context: NSExtensionContext) {
        let item = NSExtensionItem()
        item.attachments = [NSItemProvider(contentsOf: Bundle.main.url(forResource: "blockerList", withExtension: "json"))!]
        context.completeRequest(returningItems: [item])
    }
}
