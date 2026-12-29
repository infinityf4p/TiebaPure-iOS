import SafariServices
import SwiftUI

enum ReaderLink: Equatable {
    case tieba(ExternalRoute)
    case website(URL)

    init?(_ url: URL) {
        // Never dispatch custom schemes from user-generated post content.
        guard let safe = TiebaURL.webpage(url.absoluteString) else { return nil }
        if let route = ExternalRoute.parse(safe) {
            self = .tieba(route)
        } else {
            self = .website(safe)
        }
    }
}

typealias ReaderLinkHandler = @MainActor (ReaderLink, UIView) -> Void

private enum ReaderLinkHandlerKey: EnvironmentKey {
    static var defaultValue: ReaderLinkHandler? { nil }
}

extension EnvironmentValues {
    var openReaderLink: ReaderLinkHandler? {
        get { self[ReaderLinkHandlerKey.self] }
        set { self[ReaderLinkHandlerKey.self] = newValue }
    }
}

/// Each reader, including a presented subpost sheet, owns its native route.
/// The toolbar action for the current page keeps using the system's openURL.
struct ReaderLinkPresenter: ViewModifier {
    let account: Account?
    @State private var route: ExternalRoute?

    func body(content: Content) -> some View {
        content
            .environment(\.openReaderLink, open)
            .fullScreenCover(item: $route) { destination in
                ExternalRouteView(account: account, route: destination) { route = nil }
            }
    }

    @MainActor
    private func open(_ link: ReaderLink, from source: UIView) {
        switch link {
        case let .tieba(destination):
            route = destination
        case let .website(url):
            // Present Safari directly. Embedding it in SwiftUI's cover can
            // leave its toolbar visible but unresponsive on iOS 18.
            guard var presenter = source.window?.rootViewController else { return }
            while let next = presenter.presentedViewController {
                presenter = next
            }
            guard !presenter.isBeingDismissed, source.isDescendant(of: presenter.view) else { return }
            presenter.present(SFSafariViewController(url: url), animated: true)
        }
    }
}
