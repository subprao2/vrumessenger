import Combine
import Foundation

struct InventoryRoom: Decodable, Identifiable {
    struct Photo: Decodable, Identifiable {
        let index: Int
        var id: Int { index }
    }

    let id: String
    let fields: [String: String]
    let photos: [Photo]

    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: Field.self)
        id = try box.decode(String.self, forKey: Field("id"))
        photos = try box.decodeIfPresent([Photo].self, forKey: Field("photos")) ?? []
        fields = box.allKeys.reduce(into: [:]) { values, key in
            if let value = try? box.decode(String.self, forKey: key) {
                values[key.stringValue] = value
            } else if let value = try? box.decode(Double.self, forKey: key) {
                values[key.stringValue] = String(value)
            } else if let value = try? box.decode(Bool.self, forKey: key) {
                values[key.stringValue] = value ? "true" : "false"
            }
        }
    }

    var code: String { fields["unit_code"] ?? "" }
    var title: String { fields["title"] ?? code }
    var area: String { fields["area_name"] ?? "" }
    var bedrooms: Int? { number("bedrooms").flatMap { Int(exactly: $0) } }
    var price: Double? { number("monthly_rent_vnd") }
    var rent: String {
        guard let price, price > 0 else { return "Giá liên hệ" }
        return price.formatted(.number.precision(.fractionLength(0)).locale(Locale(identifier: "vi_VN"))) + " ₫/tháng"
    }
    var available: Bool? {
        let raw = fields["is_available"]
        let status = fields["availability_status"]
        if ["false", "0", "0.0"].contains(raw ?? "") || status == "unavailable" ||
            ["rented", "closed_deal"].contains(fields["status"] ?? "") { return false }
        if ["true", "1", "1.0"].contains(raw ?? "") || status == "available" { return true }
        return nil
    }
    var specifications: String {
        [bedrooms.map { $0 == 0 ? "Studio" : "\($0) phòng ngủ" },
         number("area_m2").map { "\($0.formatted()) m²" }]
            .compactMap { $0 }.joined(separator: " · ")
    }

    func shareText(language: String) -> String {
        let localized = ["en", "ru"].contains(language)
        let heading = localized ? fields["title_" + language] ?? title : title
        let description = localized ? fields["description_" + language] ?? fields["description"] : fields["description"]
        return [[code, heading].filter { !$0.isEmpty && $0 != id }.joined(separator: " · "),
                area, rent, specifications, String((description ?? "").prefix(1600))]
            .filter { !$0.isEmpty }.joined(separator: "\n")
    }

    private func number(_ key: String) -> Double? { fields[key].flatMap(Double.init) }

    private struct Field: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init(_ value: String) { stringValue = value }
        init?(stringValue: String) { self.init(stringValue) }
        init?(intValue: Int) { return nil }
    }
}

struct MarketplaceRoomReference: Decodable, Identifiable {
    let code: String
    let source: String?
    var id: String { code }
}

@MainActor
final class RoomInventoryService: ObservableObject {
    static let shared = RoomInventoryService()
    @Published private(set) var signedIn = false

    private let origin = URL(string: "https://tool.vruspeed.com")!
    private let session: URLSession
    private var identity: Identity?

    private init() {
        let config = URLSessionConfiguration.default
        config.httpCookieStorage = .shared
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
    }

    func restore() async throws {
        if identity != nil { return }
        let current: Identity = try await request("/api/auth/me")
        identity = current
        signedIn = true
    }

    func login(username: String, password: String, code: String) async throws -> Bool {
        let reply: LoginReply = try await request("/api/login", ["username": username, "password": password, "code": code])
        if reply.mfaRequired == true { return false }
        guard reply.ok == true else { throw Problem("Chưa đăng nhập được VRUSpeed.") }
        try await restore()
        return true
    }

    func status() async throws -> Connection {
        try await inventory(["action": "status"])
    }

    func connect(base: String, code: String, password: String) async throws -> Connection {
        try await inventory(["action": "login", "base": base, "code": code, "password": password])
    }

    func list(query: String, area: String = "", offset: Int = 0) async throws -> Page {
        try await inventory(["action": "list", "q": query, "area": area, "offset": offset])
    }

    func detail(_ id: String) async throws -> InventoryRoom {
        let reply: Detail = try await inventory(["action": "detail", "id": id])
        guard reply.room.id == id else { throw Problem("Thông tin phòng không khớp.") }
        return reply.room
    }

    func preview(code: String) async throws -> InventoryRoom {
        let query = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { throw Problem("Nhập mã căn để xem trước.") }
        let fallback = query.components(separatedBy: CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789").inverted)
            .filter { $0.count >= 3 && $0.rangeOfCharacter(from: .decimalDigits) != nil }.max { $0.count < $1.count }
        var queries = [query]
        if let fallback, Self.key(fallback) != Self.key(query) { queries.append(fallback) }
        for term in queries {
            for page in 0..<10 {
                try Task.checkCancellation()
                let result = try await list(query: term, offset: page * 20)
                if let match = result.rooms.first(where: { Self.key($0.code) == Self.key(query) }) {
                    let room = try await detail(match.id)
                    guard Self.key(room.code) == Self.key(query) else { throw Problem("Mã căn vừa thay đổi trong kho.") }
                    return room
                }
                if !result.more { break }
            }
        }
        throw Problem("Không tìm thấy mã căn này trong kho phòng.")
    }

    func marketplaceReference(accountID: String, threadIDs: Set<String>) async throws -> MarketplaceRoomReference? {
        guard !accountID.isEmpty, !threadIDs.isEmpty else { return nil }
        try await restore()
        let state: WebState = try await request("/api/state")
        guard let account = state.accounts.first(where: { $0.uid == accountID }) else { return nil }
        let reply: Dialogs = try await request("/api/facebook-inbox", ["action": "dialogs", "account": account.id])
        let references = reply.dialogs.filter { dialog in
            guard let url = dialog.sourceURL,
                  url.scheme == "https", url.host == "www.facebook.com",
                  let id = url.path.split(separator: "/").last else { return false }
            return threadIDs.contains(String(id))
        }.compactMap(\.unit)
        return Set(references.map { Self.key($0.code) }).count == 1 ? references.first : nil
    }

    func literalMarketplaceCode(in title: String) async throws -> MarketplaceRoomReference? {
        let listingTitle = title.range(of: " · ").map { String(title[$0.upperBound...]) } ?? title
        let pattern = #"[\p{L}\p{N}_]+(?:-[\p{L}\p{N}_]+)*"#
        let regex = try NSRegularExpression(pattern: pattern)
        let ranges = regex.matches(in: listingTitle, range: NSRange(listingTitle.startIndex..., in: listingTitle))
        let candidates = ranges.compactMap { match -> String? in
            guard let range = Range(match.range, in: listingTitle) else { return nil }
            let token = listingTitle[range]
            guard token.count >= 3, token.count <= 80, token.rangeOfCharacter(from: .decimalDigits) != nil,
                  token.rangeOfCharacter(from: .letters) != nil else { return nil }
            return String(token)
        }
        var matches: [MarketplaceRoomReference] = []
        var checked: Set<String> = []
        for token in candidates where checked.insert(Self.key(token)).inserted {
            guard checked.count <= 4 else { return nil }
            try Task.checkCancellation()
            let page = try await list(query: token)
            if let room = page.rooms.first(where: { Self.key($0.code) == Self.key(token) }) {
                matches.append(.init(code: room.code, source: "title"))
            }
        }
        return matches.count == 1 ? matches.first : nil
    }

    func photo(roomID: String, index: Int) async throws -> Data {
        var url = URLComponents(url: origin.appending(path: "api/room-inventory-photo"), resolvingAgainstBaseURL: false)!
        url.queryItems = [.init(name: "id", value: roomID), .init(name: "index", value: String(index))]
        let (data, response) = try await session.data(from: url.url!)
        try validate(data, response)
        guard response.mimeType?.hasPrefix("image/") == true, data.count <= 10 * 1024 * 1024 else {
            throw Problem("Ảnh phòng không hợp lệ hoặc vượt quá 10 MB.")
        }
        return data
    }

    private func inventory<T: Decodable>(_ body: [String: Any]) async throws -> T {
        try await restore()
        return try await request("/api/room-inventory", body)
    }

    private func request<T: Decodable>(_ path: String, _ body: [String: Any]? = nil) async throws -> T {
        var request = URLRequest(url: origin.appending(path: String(path.dropFirst())), timeoutInterval: 45)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.httpMethod = "POST"
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue(identity?.csrf, forHTTPHeaderField: "X-CSRF-Token")
        }
        let (data, response) = try await session.data(for: request)
        try validate(data, response)
        guard response.mimeType == "application/json" else { throw Problem("Máy chủ VRUSpeed không trả dữ liệu API.") }
        return try JSONDecoder().decode(T.self, from: data)
    }

    private func validate(_ data: Data, _ response: URLResponse) throws {
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 {
            identity = nil
            signedIn = false
        }
        guard (200..<300).contains(status) else {
            let error = try? JSONDecoder().decode(ServerError.self, from: data)
            throw Problem(error?.error ?? "Không truy cập được kho phòng (HTTP \(status)).", requiresLogin: status == 401)
        }
    }

    private static func key(_ value: String) -> String {
        value.precomposedStringWithCanonicalMapping.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    struct Connection: Decodable {
        let connected: Bool
        let base: String?
    }

    struct Page: Decodable {
        let rooms: [InventoryRoom]
        let more: Bool
        let areas: [String]?
    }

    struct Problem: LocalizedError {
        let errorDescription: String?
        let requiresLogin: Bool
        init(_ message: String, requiresLogin: Bool = false) {
            errorDescription = message
            self.requiresLogin = requiresLogin
        }
    }

    private struct Identity: Decodable { let csrf: String }
    private struct ServerError: Decodable { let error: String? }
    private struct Detail: Decodable { let room: InventoryRoom }
    private struct LoginReply: Decodable {
        let ok: Bool?
        let mfaRequired: Bool?
        enum CodingKeys: String, CodingKey { case ok; case mfaRequired = "mfa_required" }
    }
    private struct WebState: Decodable {
        struct Account: Decodable {
            let id: String
            let uid: String?
        }
        let accounts: [Account]
        enum CodingKeys: String, CodingKey { case accounts = "facebook_accounts" }
    }
    private struct Dialogs: Decodable {
        struct Dialog: Decodable {
            let sourceURL: URL?
            let unit: MarketplaceRoomReference?
            enum CodingKeys: String, CodingKey {
                case sourceURL = "source_url"
                case unit = "marketplace_unit"
            }
        }
        let dialogs: [Dialog]
    }
}

private final class NoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
