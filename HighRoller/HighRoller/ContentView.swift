import SwiftUI
import WebKit

struct ContentView: View {
    @EnvironmentObject var coop: CoopSession
    @AppStorage("playerName") private var name = ""
    @State private var browsing = false
    @State private var playing = false
    @State private var confirmLeave = false

    var body: some View {
        ZStack {
            Color(red: 0.05, green: 0.06, blue: 0.08).ignoresSafeArea()
            if playing {
                GameView()
                    .ignoresSafeArea()
                VStack {
                    HStack {
                        Button("Leave") { confirmLeave = true }
                            .font(.system(size: 10, weight: .semibold))
                            .padding(.horizontal, 8).padding(.vertical, 2)
                            .background(Color.black.opacity(0.35)).clipShape(Capsule())
                            .foregroundColor(.white.opacity(0.6))
                        Spacer()
                    }
                    .padding(.leading, 6).padding(.top, 2)
                    Spacer()
                }
                if coop.lost {
                    VStack(spacing: 14) {
                        Text("Lost connection to the host").font(.headline)
                        Button("Back to start") { leave() }.buttonStyle(.borderedProminent)
                    }
                    .padding(24).background(Color.black.opacity(0.9)).cornerRadius(16)
                }
            } else if browsing {
                joinScreen
            } else {
                startScreen
            }
        }
        .alert("Leave this table?", isPresented: $confirmLeave) {
            Button("Leave", role: .destructive) { leave() }
            Button("Stay", role: .cancel) {}
        } message: {
            Text(coop.mode == .host ? "Everyone at your table will be disconnected." : "You can rejoin if the host is still running.")
        }
        .onChange(of: coop.leaveRequested) { r in
            if r { coop.leaveRequested = false; leave() }
        }
        .onChange(of: coop.mode) { m in
            if m == .guest { browsing = false; playing = true }
        }
    }

    private var displayName: String { name.trimmingCharacters(in: .whitespaces).isEmpty ? UIDevice.current.name : name }

    private var startScreen: some View {
        VStack(spacing: 18) {
            Spacer()
            Text("High Roller").font(.system(size: 40, weight: .bold))
            Text("Hold'em · 5 Card Draw · Blackjack · Roulette")
                .font(.subheadline).foregroundColor(.gray)
            TextField("Your name", text: $name)
                .textFieldStyle(.roundedBorder).frame(maxWidth: 280).multilineTextAlignment(.center)
            Button {
                coop.openOnline = false; coop.startHosting(name: displayName); playing = true
            } label: { Text("Host a table").frame(maxWidth: 280).padding(.vertical, 6) }
                .buttonStyle(.borderedProminent).tint(.green)
            Button {
                coop.openOnline = false; coop.startBrowsing(name: displayName); browsing = true
            } label: { Text("Join a table").frame(maxWidth: 280).padding(.vertical, 6) }
                .buttonStyle(.bordered)
            Button {
                coop.openOnline = true; coop.startHosting(name: displayName); playing = true
            } label: { Text("Play online with a room code").frame(maxWidth: 280).padding(.vertical, 6) }
                .buttonStyle(.bordered)
            Button("Play solo against bots") { coop.openOnline = false; coop.startHosting(name: displayName); playing = true }
                .font(.footnote).foregroundColor(.gray)
            Spacer()
            Text("Phones connect directly over Wi-Fi or Bluetooth. No internet needed.")
                .font(.footnote).foregroundColor(.gray).padding(.bottom, 12)
        }
        .padding()
    }

    private var joinScreen: some View {
        VStack(spacing: 14) {
            Text("Nearby tables").font(.title2.bold()).padding(.top, 40)
            if coop.tables.isEmpty {
                Text("Looking for a host…\nAsk them to tap Host a table.")
                    .multilineTextAlignment(.center).foregroundColor(.gray).padding(.top, 20)
                ProgressView().padding(.top, 6)
            }
            ForEach(coop.tables) { t in
                Button { coop.join(t) } label: {
                    HStack { Text("\(t.name)'s table"); Spacer(); Text(coop.joining ? "Joining…" : "Join").foregroundColor(.green) }
                        .padding().background(Color.white.opacity(0.08)).cornerRadius(12)
                }
                .disabled(coop.joining).foregroundColor(.white)
            }
            if !coop.notice.isEmpty { Text(coop.notice).font(.footnote).foregroundColor(.orange) }
            Spacer()
            Button("Back") { coop.stop(); browsing = false }.padding(.bottom, 20)
        }
        .padding(.horizontal, 20)
    }

    private func leave() {
        coop.stop(); coop.lost = false; coop.notice = ""
        playing = false; browsing = false
    }
}

/// The game itself: the bundled index.html, with the Coop bridge injected.
struct GameView: UIViewRepresentable {
    @EnvironmentObject var coop: CoopSession

    final class Nav: NSObject, WKNavigationDelegate {
        func show(_ web: WKWebView, _ msg: String) {
            let html = "<body style='background:#0d1117;color:#fff;font:16px -apple-system;padding:60px 24px'><h3>High Roller could not load</h3><p>\(msg)</p></body>"
            web.loadHTMLString(html, baseURL: nil)
        }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { show(webView, error.localizedDescription) }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { show(webView, error.localizedDescription) }
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { webView.reload() }
    }

    func makeCoordinator() -> Nav { Nav() }

    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.mediaTypesRequiringUserActionForPlayback = []
        cfg.allowsInlineMediaPlayback = true
        let handler = CoopMessageHandler(coop: coop)
        cfg.userContentController.add(handler, name: "coop")
        cfg.userContentController.addUserScript(
            WKUserScript(source: coop.userScript(), injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let web = WKWebView(frame: .zero, configuration: cfg)
        web.navigationDelegate = context.coordinator
        web.isOpaque = false
        web.backgroundColor = UIColor(red: 0.05, green: 0.06, blue: 0.08, alpha: 1)
        web.scrollView.backgroundColor = web.backgroundColor
        web.scrollView.bounces = false
        web.scrollView.contentInsetAdjustmentBehavior = .never
        coop.web = web
        if let url = Bundle.main.url(forResource: "index", withExtension: "html") {
            web.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        } else {
            context.coordinator.show(web, "index.html is missing from the app. In Xcode, select index.html and tick the HighRoller target under Target Membership.")
        }
        return web
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
