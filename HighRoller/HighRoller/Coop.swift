import Foundation
import MultipeerConnectivity
import WebKit
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Nearby (no internet needed) multiplayer for High Roller.
/// One phone hosts the table and is the authority; the others join over Wi-Fi / Bluetooth.
/// The web game talks to this through `window.Coop`, injected by `userScript(...)`.
final class CoopSession: NSObject, ObservableObject {
    enum Mode { case none, host, guest }
    struct Table: Identifiable { let id: String; let peer: MCPeerID; let name: String }

    static let service = "hr-casino"
    private static let colors = ["#3ddc97", "#6cb6ff", "#ff7b72", "#ffd166", "#c792ea", "#ffa657", "#56d4dd", "#f78fb3",
                                 "#a5d6a7", "#90caf9", "#ef9a9a", "#fff59d", "#ce93d8", "#ffcc80", "#80deea", "#f48fb1"]

    @Published var mode: Mode = .none
    @Published var tables: [Table] = []
    @Published var joining = false
    @Published var lost = false
    @Published var notice = ""
    @Published var leaveRequested = false
    var openOnline = false

    weak var web: WKWebView?
    private var myPeer: MCPeerID!
    private var session: MCSession!
    private var advertiser: MCNearbyServiceAdvertiser?
    private var browser: MCNearbyServiceBrowser?
    private var hostPeer: MCPeerID?
    private var myName = "Host"
    private var idByName: [String: Int] = [:]
    private var peerById: [Int: MCPeerID] = [:]
    private var nameById: [Int: String] = [:]
    private var nextId = 1

    // MARK: - starting / stopping

    private func makeSession(name: String) {
        stop()
        myName = String(name.trimmingCharacters(in: .whitespaces).prefix(14))
        if myName.isEmpty { myName = "Player" }
        // a short random tag keeps two phones with the same name apart; it is stripped before anyone sees it
        let tag = String((0..<3).map { _ in "abcdefghjkmnpqrstuvwxyz23456789".randomElement()! })
        myPeer = MCPeerID(displayName: "\(myName)|\(tag)")
        session = MCSession(peer: myPeer, securityIdentity: nil, encryptionPreference: .none)
        session.delegate = self
    }

    func startHosting(name: String) {
        makeSession(name: name)
        idByName = [:]; peerById = [:]; nameById = [:]; nextId = 1
        let adv = MCNearbyServiceAdvertiser(peer: myPeer, discoveryInfo: ["host": myName], serviceType: Self.service)
        adv.delegate = self
        adv.startAdvertisingPeer()
        advertiser = adv
        mode = .host
        lost = false
    }

    func startBrowsing(name: String) {
        makeSession(name: name)
        tables = []
        let br = MCNearbyServiceBrowser(peer: myPeer, serviceType: Self.service)
        br.delegate = self
        br.startBrowsingForPeers()
        browser = br
        mode = .none
        lost = false
        joining = false
    }

    func join(_ table: Table) {
        joining = true
        hostPeer = table.peer
        browser?.invitePeer(table.peer, to: session, withContext: nil, timeout: 20)
    }

    func stop() {
        advertiser?.stopAdvertisingPeer(); advertiser = nil
        browser?.stopBrowsingForPeers(); browser = nil
        session?.disconnect()
        hostPeer = nil; tables = []; joining = false
        mode = .none
    }

    // MARK: - what the web page gets

    /// Script injected before the page loads. Defines `window.Coop`.
    func userScript() -> String {
        let isHost = mode == .host
        let players = isHost ? playersJSON() : "[]"
        let saved = UserDefaults.standard.string(forKey: "hrSaved") ?? "null"
        return """
        window.HR_SAVED = \(saved);
        window.HR_OPEN_ONLINE = \(openOnline ? "true" : "false");
        window.Coop = { active: true, isHost: \(isHost), players: \(players), onmessage: null, onplayers: null, onai: null, aiOK: \(isHost && AIPlayer.available),
          ai: function (id, persona, prompt) { window.webkit.messageHandlers.coop.postMessage({ sys: "ai", id: id, persona: persona, prompt: prompt }); },
          save: function (o) { window.webkit.messageHandlers.coop.postMessage({ sys: "save", json: JSON.stringify(o) }); },
          leave: function () { window.webkit.messageHandlers.coop.postMessage({ sys: "leave" }); },
          send: function (msg, to) { window.webkit.messageHandlers.coop.postMessage({ to: (to === undefined ? 0 : to), d: msg }); } };
        window.__coopRecv = function (from, d) { if (window.Coop.onmessage) window.Coop.onmessage(from, d); };
        window.__aiReply = function (id, text) { if (window.Coop.onai) window.Coop.onai(id, text); };
        window.__coopPlayers = function (pl) { window.Coop.players = pl; if (window.Coop.onplayers) window.Coop.onplayers(pl); };
        """
    }

    private func playersJSON() -> String {
        var list: [[String: Any]] = [["id": 0, "name": myName, "color": Self.colors[0]]]
        for id in peerById.keys.sorted() {
            list.append(["id": id, "name": nameById[id] ?? "Player \(id)", "color": Self.colors[id % Self.colors.count]])
        }
        let data = (try? JSONSerialization.data(withJSONObject: list)) ?? Data("[]".utf8)
        return String(data: data, encoding: .utf8) ?? "[]"
    }

    private func pushPlayers() {
        guard mode == .host else { return }
        let js = "window.__coopPlayers && window.__coopPlayers(\(playersJSON()))"
        DispatchQueue.main.async { self.web?.evaluateJavaScript(js, completionHandler: nil) }
    }

    private func deliver(from: Int, data: Data) {
        guard let json = String(data: data, encoding: .utf8) else { return }
        let js = "window.__coopRecv && window.__coopRecv(\(from), \(json))"
        DispatchQueue.main.async { self.web?.evaluateJavaScript(js, completionHandler: nil) }
    }

    /// Sends an on-device AI answer (or nil on failure) back to the page.
    func aiReply(id: Int, text: String?) {
        let t: Any = text ?? NSNull()
        guard let data = try? JSONSerialization.data(withJSONObject: [id, t]),
              let arr = String(data: data, encoding: .utf8) else { return }
        let js = "window.__aiReply && window.__aiReply.apply(null, \(arr))"
        DispatchQueue.main.async { self.web?.evaluateJavaScript(js, completionHandler: nil) }
    }

    /// Called by the web view when the page calls `Coop.send`.
    func fromWeb(to: Int, body: Any) {
        guard JSONSerialization.isValidJSONObject(["d": body]),
              let data = try? JSONSerialization.data(withJSONObject: body, options: [.fragmentsAllowed]) else { return }
        if mode == .host {
            if let peer = peerById[to], session.connectedPeers.contains(peer) {
                try? session.send(data, toPeers: [peer], with: .reliable)
            }
        } else if let host = hostPeer, session.connectedPeers.contains(host) {
            try? session.send(data, toPeers: [host], with: .reliable)
        }
    }
}

// MARK: - Multipeer delegates

extension CoopSession: MCSessionDelegate {
    func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        DispatchQueue.main.async {
            if self.mode == .host {
                switch state {
                case .connected:
                    let name = peerID.displayName
                    let id = self.idByName[name] ?? { let n = self.nextId; self.nextId += 1; self.idByName[name] = n; return n }()
                    self.peerById[id] = peerID
                    self.nameById[id] = String(name.split(separator: "|").first ?? "Player")
                    self.pushPlayers()
                case .notConnected:
                    if let id = self.idByName[peerID.displayName] {
                        self.peerById[id] = nil
                        self.pushPlayers()
                    }
                default: break
                }
            } else if peerID == self.hostPeer {
                switch state {
                case .connected:
                    self.joining = false
                    self.browser?.stopBrowsingForPeers()
                    self.mode = .guest
                case .notConnected:
                    self.joining = false
                    if self.mode == .guest { self.lost = true }
                    else { self.notice = "Could not join that table. Try again." }
                default: break
                }
            }
        }
    }

    func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
        if mode == .host {
            guard let id = idByName[peerID.displayName] else { return }
            deliver(from: id, data: data)
        } else {
            deliver(from: 0, data: data)
        }
    }

    func session(_ session: MCSession, didReceive stream: InputStream, withName streamName: String, fromPeer peerID: MCPeerID) {}
    func session(_ session: MCSession, didStartReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, with progress: Progress) {}
    func session(_ session: MCSession, didFinishReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, at localURL: URL?, withError error: Error?) {}
}

extension CoopSession: MCNearbyServiceAdvertiserDelegate {
    func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didReceiveInvitationFromPeer peerID: MCPeerID,
                    withContext context: Data?, invitationHandler: @escaping (Bool, MCSession?) -> Void) {
        invitationHandler(session.connectedPeers.count < 15, session)
    }
}

extension CoopSession: MCNearbyServiceBrowserDelegate {
    func browser(_ browser: MCNearbyServiceBrowser, foundPeer peerID: MCPeerID, withDiscoveryInfo info: [String: String]?) {
        let t = Table(id: peerID.displayName, peer: peerID, name: info?["host"] ?? String(peerID.displayName.split(separator: "|").first ?? "Host"))
        DispatchQueue.main.async {
            self.tables.removeAll { $0.id == t.id }
            self.tables.append(t)
        }
    }

    func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {
        DispatchQueue.main.async { self.tables.removeAll { $0.peer == peerID } }
    }
}

// MARK: - Web view bridge

final class CoopMessageHandler: NSObject, WKScriptMessageHandler {
    weak var coop: CoopSession?
    init(coop: CoopSession) { self.coop = coop }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        if let b = message.body as? [String: Any], let sys = b["sys"] as? String {
            if sys == "save", let j = b["json"] as? String, let data = j.data(using: .utf8),
               (try? JSONSerialization.jsonObject(with: data)) != nil { UserDefaults.standard.set(j, forKey: "hrSaved") }
            else if sys == "leave" { DispatchQueue.main.async { self.coop?.leaveRequested = true } }
            else if sys == "ai", let id = b["id"] as? Int, let persona = b["persona"] as? String, let prompt = b["prompt"] as? String {
                AIPlayer.ask(persona: persona, prompt: prompt) { [weak self] text in self?.coop?.aiReply(id: id, text: text) }
            }
            return
        }
        guard let body = message.body as? [String: Any], let d = body["d"] else { return }
        let to = (body["to"] as? Int) ?? 0
        coop?.fromWeb(to: to, body: d)
    }
}


// MARK: - On-device AI (Apple Foundation Models, iOS 26+ with Apple Intelligence)

enum AIPlayer {
    static var available: Bool {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            if case .available = SystemLanguageModel.default.availability { return true }
        }
        #endif
        return false
    }

    /// Asks the on-device model for one move. Calls `completion` with nil when the model is unavailable or fails.
    static func ask(persona: String, prompt: String, completion: @escaping (String?) -> Void) {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            Task {
                do {
                    let session = LanguageModelSession(instructions: persona)
                    let response = try await session.respond(to: prompt)
                    completion(response.content)
                } catch {
                    completion(nil)
                }
            }
            return
        }
        #endif
        completion(nil)
    }
}
