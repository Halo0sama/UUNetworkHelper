import Foundation

let folder = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Application Support/UU Remote WARP/Wi-Fi")
let rulesURL = folder.appendingPathComponent("networks.json")
let stateURL = folder.appendingPathComponent("network-state.json")

struct Rules: Codable, Equatable {
    var networks: [String]
    var enabled = true
    var grace = 20
    var warp = false

    static func load() throws -> Self {
        if FileManager.default.fileExists(atPath: rulesURL.path) {
            return try JSONDecoder().decode(Self.self, from: Data(contentsOf: rulesURL))
        }
        return Rules(networks: [])
    }

    func save() throws {
        try JSONEncoder().encode(self).write(to: rulesURL, options: .atomic)
    }

    func matches(_ name: String) -> Bool {
        enabled && networks.contains { $0.utf8.elementsEqual(name.utf8) }
    }
}

struct Live: Codable, Equatable {
    var name: String?
    var mode = "pending"
    var issue: String?
    var updated = Date()
}
