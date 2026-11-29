import Foundation

public actor CacheStore {
    public let fileURL: URL
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init(fileURL: URL) {
        self.fileURL = fileURL
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        self.encoder = encoder
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let raw = try container.decode(String.self)
            guard let date = ISO8601Parsing.date(from: raw) else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unreadable date")
            }
            return date
        }
        self.decoder = decoder
    }

    public init(paths: AppPaths) {
        self.init(fileURL: paths.cacheFile)
    }

    public func load() -> UsageSnapshot? {
        guard let data = try? SecureFile.read(fileURL) else { return nil }
        return try? decoder.decode(UsageSnapshot.self, from: data)
    }

    public func save(_ snapshot: UsageSnapshot) throws {
        try SecureFile.write(encoder.encode(snapshot), to: fileURL)
    }

    public func clear() throws {
        try SecureFile.remove(fileURL)
    }
}
