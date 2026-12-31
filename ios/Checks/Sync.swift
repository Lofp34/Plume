import Foundation

@main struct LexiconChecks {
    static func main() async throws {
        // Clé publique factice et document synthétique émis par Node pour ce test.
        let key = try LexiconKey(" 00010203-04050607 08090A0B-0C0D0E0F ")
        guard (try? LexiconKey("0000")) == nil else { fatalError("Code invalide accepté") }
        let incomingBox = CommandLine.arguments[1]
        let remote = try key.open(incomingBox)
        precondition(remote.count == 1 && remote.first?.to == "Été")
        let invalid = try LexiconKey("11111111111111111111111111111111")
        precondition((try? invalid.open(incomingBox)) == nil)
        let over = String(repeating:"x", count:1_500_001)
        do { _ = try key.open(over); fatalError("Taille ignorée") } catch SyncIssue.size {}
        let from = "  L’E\u{301}TE\u{301}  DE    TEST  "
        let rule = Rule(from:from, to:"Local")
        precondition(rule.key == remote[0].key)
        let sample = [Rule(from:"Charline",to:"Charlène")]
        var local = LexiconBook(sample + [rule])
        precondition(local.entries.map(\.rev) == [1,1])
        let needsWrite = try local.merge(remote)
        precondition(needsWrite && local.entries.last?.to == "Été")
        let rerun = try local.merge(local.entries)
        precondition(!rerun)
        let before = local.rules(keeping:[])
        var disabled = before
        disabled[1].enabled = false
        local.edited(disabled)
        precondition(local.entries.last?.rev == 2 && local.entries.last?.enabled == false)
        local.edited(sample)
        precondition(local.entries.last?.rev == 3 && local.entries.last?.deleted == true)
        let saved = try JSONEncoder().encode(local)
        var reopened = try JSONDecoder().decode(LexiconBook.self,from:saved)
        _ = try reopened.merge([LexiconRecord(rule,rev:3,device:"ffffffff-ffff-4fff-8fff-ffffffffffff")])
        precondition(reopened == local)
        reopened.edited(before)
        precondition(reopened.entries.last?.rev == 4 && reopened.entries.last?.deleted == false)
        reopened.edited([Rule(from:"Expression renommée",to:"Bonjour")])
        precondition(reopened.entries.count == 3 && reopened.entries.filter(\.deleted).count == 2)
        let low = LexiconRecord(rule,rev:5,device:"00000000-0000-4000-8000-000000000000")
        let high = LexiconRecord(rule,rev:5,device:"ffffffff-ffff-4fff-8fff-ffffffffffff")
        precondition(high.supersedes(low) && !low.supersedes(high))
        // Une écriture concurrente change l’ETag entre le premier GET et le premier PUT.
        var calls = 0
        let target = URL(string:"https://example.org/api/lexicon")!
        precondition(LexiconAPI.endpoint == nil)
        precondition(LexiconAPI.syncURL(host:"example.org") == target)
        for host in ["", ".", "https://example.org", "example.org/path", "example.org:987", "example.org@invalid.tld"] {
            precondition(LexiconAPI.syncURL(host:host) == nil)
        }
        let disabledAPI = LexiconAPI(key:key) { _ in fatalError("Requête réseau sans serveur configuré") }
        do { _ = try await disabledAPI.synchronize(local); fatalError("Synchronisation sans serveur") }
        catch SyncIssue.server {}
        let api = LexiconAPI(key:key,endpoint:target) { request in
            precondition(request.url == target)
            precondition(request.value(forHTTPHeaderField:"Authorization") == "Bearer " + key.bearer)
            calls += 1
            var response: [String:Any] = ["version":1]
            var status = 200
            if calls == 1 || calls == 3 {
                precondition(request.httpMethod == "GET")
                response["etag"] = calls == 1 ? NSNull() as Any : "v1"
                response["box"] = calls == 1 ? NSNull() as Any : incomingBox
            } else {
                precondition(request.httpMethod == "PUT")
                let body = try JSONSerialization.jsonObject(with:request.httpBody!) as! [String:Any]
                precondition(body.count == 3 && body["version"] as? Int == 1)
                let entries = try key.open(body["box"] as! String)
                if calls == 2 {
                    precondition(body["etag"] is NSNull && entries.count == 1)
                    status = 409
                } else {
                    precondition(calls == 4 && body["etag"] as? String == "v1" && entries.count == 2)
                    response["etag"] = "v2"
                }
            }
            return (try JSONSerialization.data(withJSONObject:response),
                    HTTPURLResponse(url:request.url!,statusCode:status,httpVersion:nil,headerFields:nil)!)
        }
        let merged = try await api.synchronize(LexiconBook(sample))
        precondition(calls == 4 && merged.entries.count == 2 && merged.associated)
        let offline = LexiconAPI(key:key,endpoint:target) { _ in throw URLError(.notConnectedToInternet) }
        do { _ = try await offline.synchronize(local); fatalError("Panne réseau ignorée") }
        catch let e as URLError { precondition(e.code == .notConnectedToInternet && local.entries.last?.deleted == true) }
        print(key.bearer)
        print(try key.seal(merged.entries))
    }
}
