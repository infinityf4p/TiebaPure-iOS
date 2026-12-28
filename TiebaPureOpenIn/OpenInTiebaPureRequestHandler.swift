import Foundation
import UniformTypeIdentifiers

final class OpenInTiebaPureRequestHandler: NSObject, NSExtensionRequestHandling {
    func beginRequest(with context: NSExtensionContext) {
        guard let provider = context.inputItems
            .compactMap({ $0 as? NSExtensionItem })
            .flatMap({ $0.attachments ?? [] })
            .first(where: {
                $0.hasItemConformingToTypeIdentifier(UTType.propertyList.identifier)
            }) else {
            Self.finish(context, result: [SafariActionPayload.errorMessageKey: "没有找到可打开的贴吧网页链接。"])
            return
        }

        let reply = SafariActionReply(context: context)
        provider.loadItem(
            forTypeIdentifier: UTType.propertyList.identifier,
            options: nil
        ) { item, _ in
            let result = SafariActionPayload.result(from: item)
            DispatchQueue.main.async {
                guard let context = reply.takeContext() else { return }
                Self.finish(context, result: result)
            }
        }
    }

    private static func finish(_ context: NSExtensionContext, result: [String: String]) {
        let finalizeArguments: [String: Any] = [
            NSExtensionJavaScriptFinalizeArgumentKey: result
        ]
        let provider = NSItemProvider(
            item: finalizeArguments as NSDictionary,
            typeIdentifier: UTType.propertyList.identifier
        )
        let output = NSExtensionItem()
        output.attachments = [provider]
        context.completeRequest(returningItems: [output], completionHandler: nil)
    }
}
