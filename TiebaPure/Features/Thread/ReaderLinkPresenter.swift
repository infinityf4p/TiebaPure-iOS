import SafariServices
import SwiftUI

enum ReaderLink: Identifiable, Equatable {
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

    var id: String {
        switch self {
        case let .tieba(route): route.id
        case let .website(url): url.absoluteString
        }
    }
}

private enum ReaderLinkHandlerKey: EnvironmentKey {
    static var defaultValue: ((ReaderLink) -> Void)? { nil }
}

extension EnvironmentValues {
    var openReaderLink: ((ReaderLink) -> Void)? {
        get { self[ReaderLinkHandlerKey.self] }
        set { self[ReaderLinkHandlerKey.self] = newValue }
    }
}

/// Give a presented subpost sheet its own presenter. The toolbar action for
/// opening the current page in a browser keeps using the system's openURL.
struct ReaderLinkPresenter: ViewModifier {
    let account: Account?
    @State private var link: ReaderLink?

    func body(content: Content) -> some View {
        content
            .environment(\.openReaderLink, { link = $0 })
            .fullScreenCover(item: $link) { destination in
                switch destination {
                case let .tieba(route):
                    ExternalRouteView(account: account, route: route) { link = nil }
                case let .website(url):
                    ReaderBrowser(url: url)
                        .ignoresSafeArea()
                }
            }
    }
}

private struct ReaderBrowser: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> SFSafariViewController {
        SFSafariViewController(url: url)
    }

    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}
