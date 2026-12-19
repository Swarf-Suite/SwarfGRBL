import Foundation
import SGCore
import SGLibrary
import SGMachine
import Testing

@testable import SGNet

@Suite struct LinkAuthTests {
    @Test func codesAreReadableAndCompareLoosely() {
        let code = LinkAuth.newCode()
        #expect(code.count == 14 && code.split(separator: "-").count == 3)
        #expect(!code.contains("0") && !code.contains("O") && !code.contains("1") && !code.contains("I"))
        #expect(LinkAuth.newCode() != code)
        #expect(LinkAuth.normalize(" abcd-efgh ") == "ABCDEFGH")
    }

    @Test func aProofOnlyAnswersItsOwnCodeNonceAndRole() {
        let p = LinkAuth.proof(code: "ABCD-EFGH-JKMN", nonce: "n1", role: .agent)
        #expect(LinkAuth.verify(p, code: "abcd efgh jkmn", nonce: "n1", role: .agent))
        #expect(!LinkAuth.verify(p, code: "ABCD-EFGH-JKMP", nonce: "n1", role: .agent))
        #expect(!LinkAuth.verify(p, code: "ABCD-EFGH-JKMN", nonce: "n2", role: .agent))
        // Reflected back at the Mac that sent the nonce.
        #expect(!LinkAuth.verify(p, code: "ABCD-EFGH-JKMN", nonce: "n1", role: .hub))
        #expect(!LinkAuth.verify(p, code: "", nonce: "n1", role: .agent))
        #expect(!LinkAuth.verify("not base64!", code: "ABCD-EFGH-JKMN", nonce: "n1", role: .agent))
    }
}

/// A device on the network that opens the hub's /link without the pairing code.
final class Intruder: @unchecked Sendable {
    let task: URLSessionWebSocketTask
    init(_ port: Int) {
        task = URLSession.shared.webSocketTask(with: URL(string: "ws://127.0.0.1:\(port)/link")!)
        task.resume()
    }
    func send(_ m: LinkMessage) async throws {
        try await task.send(.string(String(decoding: try JSONEncoder().encode(m), as: UTF8.self)))
    }
    /// The next message, or nil once the hub has closed the link.
    func next() async -> LinkMessage? {
        guard case .string(let s)? = try? await task.receive() else { return nil }
        return try? JSONDecoder().decode(LinkMessage.self, from: Data(s.utf8))
    }
    func hello(role: Role = .agent) -> Hello {
        Hello(name: "Intruder", role: role, version: linkProtocolVersion, replica: UUID().uuidString, nonce: LinkAuth.nonce())
    }
}

@Suite(.serialized) struct PairingTests {
    @Test func aWrongCodeIsRefused() async throws {
        let m = Macs()
        try await m.startHub()
        let hubToasts = await Toasts(m.hub)
        try await m.startAgent(linkCode: "WRNG-CODE-2345")
        defer { Task { await m.stop() } }
        #expect(await until { await hubToasts.has("Garage has a different pairing code. Copy the hub’s code into the agent’s Settings") })
        try await Task.sleep(for: .milliseconds(600))
        #expect(await m.hub.isLinked == false)
        #expect(await m.agent.isLinked == false)
    }

    @Test func anAgentWithNoCodeIsToldToEnterOne() async throws {
        let m = Macs()
        try await m.startHub()
        let agentLib = try await m.agentBox.open()
        let url = URL(string: "ws://127.0.0.1:\(await m.hub.port!)/link")!
        m.agent = Instance(InstanceOptions(name: "Garage", role: .agent, hubURL: url, machine: .none, pollMs: 50, redialSeconds: 0.2), library: agentLib)
        let agentToasts = await Toasts(m.agent)
        try await m.agent.start()
        defer { Task { await m.stop() } }
        #expect(await until { await agentToasts.has("Enter the hub’s pairing code in Settings to link to Design") })
        #expect(await m.hub.isLinked == false)
    }

    @Test func nothingIsTakenOrSentBeforePairing() async throws {
        let m = Macs()
        try await m.startHub(machine: fastSim)
        defer { Task { await m.stop() } }
        let x = Intruder(await m.hub.port!)
        try await x.send(.hello(x.hello()))
        // Commands, and a fake answer, before pairing: none of it moves the machine.
        try await x.send(.cmd(id: "1", command: .connect(port: nil), by: "Intruder"))
        try await x.send(.auth(proof: Data(repeating: 7, count: 32).base64EncodedString()))
        var got: [LinkMessage] = []
        while let msg = await x.next() { got.append(msg) }
        // Only the hub's hello and its own answer came back (no snapshot, no result), then it hung up.
        #expect(got.count == 2)
        if case .hello(let h)? = got.first { #expect(h.nonce?.isEmpty == false) } else { Issue.record("no hello") }
        if got.count > 1, case .auth = got[1] {} else { Issue.record("no auth") }
        try await Task.sleep(for: .milliseconds(300))
        #expect(await m.hub.owner() == .none)
        #expect(await m.hub.isLinked == false)
    }

    @Test func anUnpairedLinkDoesntPushThePairedAgentOff() async throws {
        let m = Macs()
        try await m.startHub()
        try await m.startAgent()
        defer { Task { await m.stop() } }
        #expect(await m.linked())
        let x = Intruder(await m.hub.port!)
        try await x.send(.hello(x.hello()))
        _ = await x.next()
        try await Task.sleep(for: .milliseconds(500))
        #expect(await m.hub.isLinked)
        #expect(await m.hub.state().link.agentName == "Garage")
        x.task.cancel(with: .goingAway, reason: nil)
    }

    @Test func aStalledHandshakeIsDropped() async throws {
        let m = Macs()
        try await m.startHub()
        defer { Task { await m.stop() } }
        let x = Intruder(await m.hub.port!)
        // Says nothing: the hub closes it after its handshake time.
        _ = await x.next()
        let start = Date()
        while await x.next() != nil {}
        #expect(Date().timeIntervalSince(start) < 15)
    }
}

@Suite(.serialized) struct CommandOriginTests {
    @Test func webPagesCantSendCommands() async throws {
        let m = Macs()
        try await m.startHub(machine: fastSim)
        defer { Task { await m.stop() } }
        let base = await m.base
        let port = await m.hub.port!
        let body = Data(#"{"type":"connect"}"#.utf8)
        for headers in [
            ["Origin": "http://evil.example"],
            ["Origin": "null", "Content-Type": "text/plain"],
            ["Sec-Fetch-Site": "cross-site", "Sec-Fetch-Mode": "no-cors"],
            ["Host": "evil.example:\(port)"],
        ] {
            let r = try await http("POST", "\(base)/api/command", body: body, headers: headers)
            #expect(r.status == 403, "\(headers)")
        }
        #expect(await m.hub.owner() == .none)
        // A script (curl, swarfgrbl-cli) still can, by localhost or 127.0.0.1.
        #expect(try await http("POST", "http://localhost:\(port)/api/command", body: body).status == 200)
    }
}
