import Foundation

public struct BlockConfiguration: Codable {
    public let sites: [String]
    /// Apps closed for the whole session. Absent in configs written by
    /// builds before app blocking existed, so it decodes as empty.
    public let apps: [BlockedApp]
    public let startTime: Date
    public let endTime: Date

    public init(sites: [String], apps: [BlockedApp] = [], startTime: Date, endTime: Date) {
        self.sites = sites
        self.apps = apps
        self.startTime = startTime
        self.endTime = endTime
    }

    private enum CodingKeys: String, CodingKey {
        case sites, apps, startTime, endTime
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sites = try c.decode([String].self, forKey: .sites)
        apps = try c.decodeIfPresent([BlockedApp].self, forKey: .apps) ?? []
        startTime = try c.decode(Date.self, forKey: .startTime)
        endTime = try c.decode(Date.self, forKey: .endTime)
    }
}
