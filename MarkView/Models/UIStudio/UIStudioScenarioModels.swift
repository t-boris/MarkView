import Foundation

// A saved situation of the interface: what a scenario restores and which browser features it answers in place of the Mac.

/// An answer a scenario puts in place of a rule's normal one: an error, an empty list, a delay (loading) (SIM-11).
struct StudioOverride: Codable, Hashable, Sendable {
    /// The rule it changes, by id; or `method` and `path` of a rule.
    var ruleId: String? = nil
    var method: String? = nil
    var path: String? = nil
    var status: Int? = nil
    var body: StudioJSON? = nil
    var delayMs: Int? = nil
    /// A list answers `[]` (and a detail answers 404).
    var empty: Bool? = nil
    /// The request never finishes while the scenario is shown (the loading state).
    var hang: Bool? = nil
}

/// A restoration step (SCN-02): the UI state is rebuilt by explicit actions, not from a memory snapshot.
struct StudioStep: Codable, Hashable, Sendable {
    enum Action: String, Codable, Sendable { case click, type, wait, navigate, press }
    var action: Action
    var selector: String? = nil
    var text: String? = nil
    var ms: Int? = nil
}

struct StudioViewport: Codable, Hashable, Sendable {
    var width: Int
    var height: Int

    static let presets: [(name: String, viewport: StudioViewport)] = [
        ("Desktop", StudioViewport(width: 1280, height: 800)),
        ("Desktop HD", StudioViewport(width: 1440, height: 900)),
        ("Desktop Full HD", StudioViewport(width: 1920, height: 1080)),
        ("Desktop QHD", StudioViewport(width: 2560, height: 1440)),
        ("Laptop", StudioViewport(width: 1024, height: 700)),
        ("Tablet", StudioViewport(width: 768, height: 1024)),
        ("Phone", StudioViewport(width: 390, height: 844)),
    ]
}

/// The test user of a scenario (test credentials only, never a real account).
struct StudioRole: Codable, Hashable, Sendable {
    var name: String
    var user: StudioJSON
    var token: String = "markview-test-token"

    static let tester = StudioRole(name: "tester", user: .object([
        "id": .string("user-1"), "name": .string("Test User"), "email": .string("tester@example.test"), "role": .string("member"),
    ]))
}

/// A saved situation of the interface (SCN-01): route, baseline data, role, response rules, viewport, theme, locale, seed,
/// test time and restoration steps. The baseline never changes because a session changed its data (CAP-01).
struct StudioScenario: Codable, Hashable, Identifiable, Sendable {
    enum Kind: String, Codable, CaseIterable, Sendable { case populated, empty, loading, error, detail, editing, custom }
    enum Theme: String, Codable, Sendable { case light, dark }

    var id: String
    var revision = 1
    var name: String
    var kind: Kind = .custom
    var route = "/"
    /// Baseline records by entity; nil = the environment's seed.
    var data: [String: [StudioJSON]]? = nil
    var role: StudioRole = .tester
    var overrides: [StudioOverride] = []
    var viewport = StudioViewport(width: 1280, height: 800)
    var theme: Theme = .light
    var locale = "en-US"
    var timeZone: String? = nil
    var seed: UInt32 = 1
    /// Mid-month at noon UTC: the same date and year in every time zone, so a server and a page in different zones agree (DEC-006).
    var testTime = Date(timeIntervalSince1970: 1_768_478_400) // 2026-01-15T12:00:00Z
    var steps: [StudioStep] = []
    /// A page the scenario's restoration must reach; absent in scenarios saved before this check.
    var expectedPath: String? = nil
    /// A visible destination element to verify after restoration, when known.
    var expectedSelector: String? = nil
    /// The contracts this scenario was saved against (`StudioScenarioCompatibility.fingerprint`).
    var contractFingerprint = ""
    var updated = Date()
    /// What the page gets for location, clipboard, camera and microphone, and notifications (REQ-008). Optional, so that
    /// scenarios saved before it still load; nil is the default profile.
    var browser: StudioBrowserProfile? = nil
    /// What the scenario is for: the request a context change made it from (REQ-013). Optional, so that scenarios saved
    /// before it still load.
    var description: String? = nil

    var browserProfile: StudioBrowserProfile { browser ?? StudioBrowserProfile() }
}

/// The browser features a scenario answers in place of the Mac (REQ-008). The page runtime gives the page the scenario's
/// place, a clipboard of its own, a test stream and notifications that are listed in Studio; the Mac's location,
/// clipboard, camera, microphone and notification center are never used.
struct StudioBrowserProfile: Codable, Hashable, Sendable {
    struct Place: Hashable, Sendable {
        var latitude: Double
        var longitude: Double
        /// Meters.
        var accuracy: Double = 25
        var label = ""

        var isValid: Bool {
            latitude.isFinite && longitude.isFinite && accuracy.isFinite
                && (-90...90).contains(latitude) && (-180...180).contains(longitude) && accuracy > 0
        }

        static let presets = [
            Place(latitude: 41.8781, longitude: -87.6298, label: "Chicago"),
            Place(latitude: 40.7128, longitude: -74.0060, label: "New York"),
            Place(latitude: 51.5074, longitude: -0.1278, label: "London"),
            Place(latitude: 52.5200, longitude: 13.4050, label: "Berlin"),
            Place(latitude: 35.6762, longitude: 139.6503, label: "Tokyo"),
        ]
    }

    enum Location: Hashable, Sendable {
        /// The person declined (PERMISSION_DENIED).
        case denied
        /// Allowed, but no position can be found (POSITION_UNAVAILABLE).
        case unavailable
        case place(Place)
    }

    /// Camera and microphone.
    enum Media: String, Codable, CaseIterable, Sendable {
        case denied
        /// A blank video track and a silent audio track; no device is opened.
        case testStream
    }

    enum NotificationPermission: String, Codable, CaseIterable, Sendable {
        /// Not asked yet: a request is answered `default`, as when the prompt is dismissed.
        case `default`
        case granted, denied
    }

    var location: Location = .denied
    /// What the page's clipboard holds when the page loads; the page's own writes replace it until the next load.
    var clipboardText = ""
    var media: Media = .denied
    var notifications: NotificationPermission = .default

    static let maxClipboard = 20_000

    private enum CodingKeys: String, CodingKey { case location, clipboardText, media, notifications }

    /// The settings as the page runtime reads them (`config.browser`). Numbers are always finite, so the runtime
    /// configuration always serializes; a place that is not valid is unavailable.
    var runtimeConfig: [String: Any] {
        var position: [String: Any] = ["kind": "denied"]
        switch location {
        case .denied: break
        case .place(let place) where place.isValid:
            position = ["kind": "place", "latitude": place.latitude, "longitude": place.longitude, "accuracy": place.accuracy,
                      "label": String(place.label.prefix(200))]
        case .unavailable, .place: position = ["kind": "unavailable"]
        }
        return ["location": position, "clipboardText": String(clipboardText.prefix(Self.maxClipboard)), "media": media.rawValue,
                "notifications": notifications.rawValue]
    }
}

extension StudioBrowserProfile {
    /// Lenient: a missing or unknown setting keeps its default, so a scenario file edited by hand still loads.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        location = (try? container.decodeIfPresent(Location.self, forKey: .location)) ?? .denied
        clipboardText = (try? container.decodeIfPresent(String.self, forKey: .clipboardText)) ?? ""
        media = (try? container.decodeIfPresent(Media.self, forKey: .media)) ?? .denied
        notifications = (try? container.decodeIfPresent(NotificationPermission.self, forKey: .notifications)) ?? .default
    }
}

/// Written as `{"kind": "place", "latitude": …, "longitude": …, "accuracy": …, "label": …}`, `{"kind": "denied"}` or
/// `{"kind": "unavailable"}`.
extension StudioBrowserProfile.Location: Codable {
    private enum Keys: String, CodingKey { case kind, latitude, longitude, accuracy, label }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: Keys.self)
        switch try container.decode(String.self, forKey: .kind) {
        case "unavailable": self = .unavailable
        case "place":
            self = .place(StudioBrowserProfile.Place(latitude: try container.decode(Double.self, forKey: .latitude),
                                                     longitude: try container.decode(Double.self, forKey: .longitude),
                                                     accuracy: (try? container.decodeIfPresent(Double.self, forKey: .accuracy)) ?? 25,
                                                     label: (try? container.decodeIfPresent(String.self, forKey: .label)) ?? ""))
        default: self = .denied
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: Keys.self)
        switch self {
        case .denied: try container.encode("denied", forKey: .kind)
        case .unavailable: try container.encode("unavailable", forKey: .kind)
        case .place(let place):
            try container.encode("place", forKey: .kind)
            try container.encode(place.latitude, forKey: .latitude)
            try container.encode(place.longitude, forKey: .longitude)
            try container.encode(place.accuracy, forKey: .accuracy)
            try container.encode(place.label, forKey: .label)
        }
    }
}
