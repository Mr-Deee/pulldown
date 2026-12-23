import UIKit
import WebKit

/// A plain browser on the site's own login page, with a Done button. Same job as LoginActivity.kt.
final class LoginViewController: UIViewController, WKNavigationDelegate {
  private let domain: String
  private let web = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
  private let address = UILabel()

  init(domain: String) {
    self.domain = domain
    super.init(nibName: nil, bundle: nil)
    modalPresentationStyle = .pageSheet
  }

  required init?(coder: NSCoder) { fatalError("not used") }

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .systemBackground
    // Always show the real host, so it's clear whose page is asking for a password.
    address.font = .preferredFont(forTextStyle: .subheadline)
    address.textColor = .secondaryLabel
    let cancel = UIButton(type: .system, primaryAction: UIAction(title: "Cancel") { [weak self] _ in
      self?.dismiss(animated: true)
    })
    let done = UIButton(type: .system, primaryAction: UIAction(title: "Done") { [weak self] _ in self?.finish() })
    done.titleLabel?.font = .preferredFont(forTextStyle: .headline)
    let bar = UIStackView(arrangedSubviews: [cancel, address, done])
    bar.spacing = 12
    bar.alignment = .center
    address.textAlignment = .center
    address.setContentHuggingPriority(.defaultLow, for: .horizontal)

    web.navigationDelegate = self
    for v in [bar, web] as [UIView] {
      v.translatesAutoresizingMaskIntoConstraints = false
      view.addSubview(v)
    }
    NSLayoutConstraint.activate([
      bar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
      bar.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor),
      bar.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor),
      web.topAnchor.constraint(equalTo: bar.bottomAnchor, constant: 8),
      web.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      web.trailingAnchor.constraint(equalTo: view.trailingAnchor),
      web.bottomAnchor.constraint(equalTo: view.bottomAnchor),
    ])
    if let url = URL(string: "https://www.\(domain)/") { web.load(URLRequest(url: url)) }
  }

  func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
    address.text = webView.url?.host
  }

  // Stay on web pages; "open in app" links would lose the login.
  func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
               decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
    let scheme = action.request.url?.scheme ?? ""
    decisionHandler(scheme == "https" || scheme == "http" || scheme == "about" ? .allow : .cancel)
  }

  private func finish() {
    let domain = self.domain
    web.evaluateJavaScript("navigator.userAgent") { agent, _ in
      if let agent = agent as? String { PulldownCore.shared.userAgent = agent }
    }
    WKWebsiteDataStore.default().httpCookieStore.getAllCookies { [weak self] cookies in
      let saved = PulldownCore.shared.saveLogin(domain: domain, cookies: cookies)
      self?.dismiss(animated: true) {
        let alert = UIAlertController(
          title: nil, message: saved ? "Login saved for \(domain)" : "No login found for \(domain)", preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        Presenter.present(alert)
      }
    }
  }

  static func clearCookies(domain: String) {
    let store = WKWebsiteDataStore.default()
    store.fetchDataRecords(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes()) { records in
      let mine = records.filter { $0.displayName == domain || $0.displayName.hasSuffix("." + domain) }
      store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), for: mine) {}
    }
  }
}
